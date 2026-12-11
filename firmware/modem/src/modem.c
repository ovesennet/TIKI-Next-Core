// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Tommy Ovesen
//
// modem.c - Hayes modem emulation for the Tiki-100 core on the ZX Spectrum
// Next, running on the modem CPU (platform/zxnext_ks3/rtl/ks3_modem.vhd).
//
// The Tiki talks to serial port A as to a Hayes modem; the ESP Wi-Fi
// module's AT firmware (normal mode, single connection) makes the TCP
// connections. See firmware/modem/README.md for the commands.
//
// Towards the ESP: ATE0, AT+CIPMUX=0, AT+CIPMODE=0 at start; ATD sends
// AT+CIPSTART="TCP","host",port; online data goes out with AT+CIPSEND=n
// (wait for '>', send n bytes, wait for SEND OK). "CLOSED" from the ESP
// means the other end hung up.
//
// Incoming data: if the ESP accepts AT+CIPRECVMODE=1 (AT firmware 1.7 and
// later), it keeps what arrives and only says "+IPD,n"; the modem fetches
// it with AT+CIPRECVDATA when the Tiki has room, so nothing is lost and
// TCP slows the other end down. Older firmware sends everything at once as
// "+IPD,n:data", and a long burst can overflow the 2 KB buffer in front of
// the modem.

#include <stdint.h>
#include "version.h"        // CORE_VERSION, made by build.ps1 from VERSION

// ---------------------------------------------------------------------------
// Hardware (ks3_modem)
// ---------------------------------------------------------------------------
__sfr __at 0x00 ST;
__sfr __at 0x01 TIKI;
__sfr __at 0x02 ESP;
__sfr __at 0x03 LINES;
__sfr __at 0x04 MS_LO;
__sfr __at 0x05 MS_HI;
__sfr __at 0xFF DBG;

#define ST_TIKI_IN   0x01   // a byte from the Tiki is waiting
#define ST_ESP_IN    0x02   // a byte from the ESP is waiting
#define ST_TIKI_ROOM 0x04   // room towards the Tiki
#define ST_ESP_ROOM  0x08   // room towards the ESP
#define ST_DTR       0x10   // DTR from the Tiki is active

static uint16_t ms(void)
{
    uint8_t lo = MS_LO;
    return lo | ((uint16_t)MS_HI << 8);
}

static uint16_t since(uint16_t t) { return (uint16_t)(ms() - t); }

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------
static uint8_t echo, verbose, quiet, dcd_mode, dtr_mode, telnet;
static uint8_t sreg[16];

static void defaults(void)
{
    uint8_t i;
    echo = 1;
    verbose = 1;
    quiet = 0;
    dcd_mode = 1;           // &C1: DCD follows the connection
    dtr_mode = 2;           // &D2: dropping DTR hangs up
    telnet = 1;             // NET1: telnet protocol on
    for (i = 0; i < 16; i++) sreg[i] = 0;
    sreg[2] = '+';          // escape character
    sreg[3] = 13;           // end of line
    sreg[4] = 10;           // line feed
    sreg[5] = 8;            // backspace
    sreg[12] = 50;          // escape guard time, 1/50 s
}

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------
static uint8_t online;      // data mode (else command mode)
static uint8_t connected;   // a TCP connection is open
static uint8_t esp_ready;   // the ESP answered and is set up
static uint8_t passive;     // the ESP is in passive receive mode

// events from the ESP (set by the parser, cleared by whoever waits)
static uint8_t ev_ok, ev_error, ev_prompt, ev_sendok, ev_sendfail, ev_closed;
static uint8_t fwd_lines;   // pass ESP lines on to the Tiki (AT+ commands)

static void update_dcd(void)
{
    LINES = (dcd_mode == 0 || connected) ? 1 : 0;
}

// ---------------------------------------------------------------------------
// Tiki side
// ---------------------------------------------------------------------------

// A byte to the Tiki. If the Tiki does not take it within 200 ms (nothing
// reads the port), it is dropped, so the modem never hangs.
static void tiki_put(uint8_t c)
{
    uint16_t t = ms();
    while (!(ST & ST_TIKI_ROOM))
        if (since(t) > 200) return;
    TIKI = c;
}

static void tiki_puts(const char *s)
{
    while (*s) tiki_put((uint8_t)*s++);
}

static void tiki_crlf(void)
{
    tiki_put(sreg[3]);
    tiki_put(sreg[4]);
}

static void tiki_dec(uint8_t v)
{
    if (v >= 100) tiki_put('0' + v / 100);
    if (v >= 10) tiki_put('0' + (v / 10) % 10);
    tiki_put('0' + v % 10);
}

#define R_OK         0
#define R_CONNECT    1
#define R_RING       2
#define R_NO_CARRIER 3
#define R_ERROR      4
#define R_NONE       255

static const char * const result_text[] = {
    "OK", "CONNECT", "RING", "NO CARRIER", "ERROR"
};

static void result(uint8_t r)
{
    if (quiet || r == R_NONE) return;
    if (verbose) {
        tiki_crlf();
        tiki_puts(result_text[r]);
        tiki_crlf();
    } else {
        tiki_dec(r);
        tiki_put(sreg[3]);
    }
}

// ---------------------------------------------------------------------------
// ESP side
// ---------------------------------------------------------------------------
static void esp_put(uint8_t c)
{
    while (!(ST & ST_ESP_ROOM))
        ;
    ESP = c;
}

static void esp_puts(const char *s)
{
    while (*s) esp_put((uint8_t)*s++);
}

static void esp_dec(uint16_t v)
{
    char buf[6];
    uint8_t n = 0;
    do {
        buf[n++] = '0' + v % 10;
        v /= 10;
    } while (v);
    while (n) esp_put(buf[--n]);
}

// --- telnet (from the other end) ---------------------------------------------
#define IAC  255
#define DONT 254
#define DO   253
#define WONT 252
#define WILL 251
#define SB   250
#define SE   240

#define SEND_MAX 128
static uint8_t sendbuf[SEND_MAX + 8];
static uint8_t sendlen;
static uint16_t send_last;
static uint8_t sp_state;        // 0 idle, 1 waiting for '>', 2 for SEND OK
static uint16_t sp_time;

// telnet answers made while a send is under way wait here
static uint8_t pend[24];
static uint8_t pend_len;

static void send_add(uint8_t c)
{
    if (sp_state != 0) {
        if (pend_len < sizeof pend) pend[pend_len++] = c;
        return;
    }
    if (sendlen < sizeof sendbuf) sendbuf[sendlen++] = c;
    send_last = ms();
}

static void send_done(void)
{
    uint8_t i;
    sp_state = 0;
    sendlen = 0;
    for (i = 0; i < pend_len; i++) send_add(pend[i]);
    pend_len = 0;
}

static uint8_t tn_state, tn_cmd;
static uint8_t tn_done[32];         // options answered (bit per option)

static void tn_reply(uint8_t cmd, uint8_t opt)
{
    uint8_t answer;
    if (tn_done[opt >> 3] & (1 << (opt & 7))) return;   // answered before
    tn_done[opt >> 3] |= 1 << (opt & 7);
    if (cmd == WILL)            // they will: we agree to echo (1) and SGA (3)
        answer = (opt == 1 || opt == 3) ? DO : DONT;
    else if (cmd == DO)         // they ask us: only SGA
        answer = (opt == 3) ? WILL : WONT;
    else
        return;                 // WONT / DONT need no answer
    send_add(IAC);
    send_add(answer);
    send_add(opt);
}

// One byte of data from the other end; returns 1 if it goes to the Tiki
// (in tn_out)
static uint8_t tn_out;
static uint8_t tn_in(uint8_t c)
{
    if (!telnet) {
        tn_out = c;
        return 1;
    }
    switch (tn_state) {
    case 0:
        if (c == IAC) { tn_state = 1; return 0; }
        tn_out = c;
        return 1;
    case 1:                                 // after IAC
        if (c == IAC) { tn_state = 0; tn_out = IAC; return 1; }
        if (c >= WILL) { tn_cmd = c; tn_state = 2; return 0; }
        if (c == SB) { tn_state = 3; return 0; }
        tn_state = 0;                       // other commands: ignored
        return 0;
    case 2:                                 // option of WILL/WONT/DO/DONT
        tn_reply(tn_cmd, c);
        tn_state = 0;
        return 0;
    case 3:                                 // subnegotiation: skipped
        if (c == IAC) tn_state = 4;
        return 0;
    default:                                // IAC in a subnegotiation
        tn_state = (c == SE) ? 0 : 3;
        return 0;
    }
}

// --- the parser of everything the ESP sends ------------------------------------
static char line[128];
static uint8_t line_len;
static uint8_t p_state;         // 0 lines, 1 +IPD length, 2 data,
                                // 3 +CIPRECVDATA length
static uint16_t ipd_left;
static uint8_t ipd_digits;

// passive receive: data waiting at the ESP, and the fetch under way
#define RD_MAX 256
static uint8_t rx_avail;        // "+IPD,n" seen: the ESP holds data
static uint8_t rd_state;        // 0 idle, 1 AT+CIPRECVDATA sent
static uint16_t rd_got;         // bytes the ESP said it sent
static uint16_t rd_time;

static uint8_t ends_with(const char *s)
{
    uint8_t n = 0, i;
    while (s[n]) n++;
    if (line_len < n) return 0;
    for (i = 0; i < n; i++)
        if (line[line_len - n + i] != s[i]) return 0;
    return 1;
}

static uint8_t is(const char *s)
{
    uint8_t i = 0;
    while (s[i]) {
        if (i >= line_len || line[i] != s[i]) return 0;
        i++;
    }
    return i == line_len;
}

static void line_done(void)
{
    if (line_len == 0) return;
    if (fwd_lines) {
        uint8_t i;
        for (i = 0; i < line_len; i++) tiki_put(line[i]);
        tiki_crlf();
    }
    if (is("OK")) ev_ok = 1;
    else if (is("ERROR") || is("FAIL")) ev_error = 1;
    else if (is("SEND OK")) ev_sendok = 1;
    else if (is("SEND FAIL")) ev_sendfail = 1;
    else if (ends_with("CLOSED")) ev_closed = 1;
}

// Handles the bytes waiting from the ESP. Data for the Tiki is only taken
// while the Tiki has room (in data mode); in command mode it is dropped.
static void esp_poll(void)
{
    uint8_t c;
    while (ST & ST_ESP_IN) {
        if (p_state == 2) {
            if (online && !(ST & ST_TIKI_ROOM)) return;
            c = ESP;
            if (tn_in(c) && online) TIKI = tn_out;
            if (--ipd_left == 0) p_state = 0;
            continue;
        }
        c = ESP;
        if (p_state == 1) {                 // +IPD,<n>: or +IPD,<n> CR LF
            if (c >= '0' && c <= '9') ipd_left = ipd_left * 10 + (c - '0');
            else if (c == ':') p_state = ipd_left ? 2 : 0;
            else {                          // passive mode: just a notice
                rx_avail = 1;
                p_state = 0;
                if (c == '\n') line_len = 0;
            }
            continue;
        }
        if (p_state == 3) {     // +CIPRECVDATA,<n>:data (1.7) or :<n>,data (2.x)
            if (c >= '0' && c <= '9') {
                ipd_left = ipd_left * 10 + (c - '0');
                ipd_digits = 1;
            } else if (ipd_digits) {
                rd_got = ipd_left;
                p_state = ipd_left ? 2 : 0;
            } else if (c != ',' && c != ':') {
                p_state = 0;
            }
            continue;
        }
        if (c == '\r') continue;
        if (c == '\n') {
            line_done();
            line_len = 0;
            continue;
        }
        if (line_len == 0 && c == '>') {    // CIPSEND prompt ("> ")
            ev_prompt = 1;
            continue;
        }
        if (line_len < sizeof line) line[line_len++] = c;
        if (line_len == 5 && line[0] == '+' && line[1] == 'I' &&
            line[2] == 'P' && line[3] == 'D' && line[4] == ',') {
            p_state = 1;
            ipd_left = 0;
            line_len = 0;
        } else if (line_len == 12 && is("+CIPRECVDATA")) {
            p_state = 3;
            ipd_left = 0;
            ipd_digits = 0;
            line_len = 0;
        }
    }
}

static void clear_events(void)
{
    ev_ok = ev_error = ev_prompt = ev_sendok = ev_sendfail = 0;
}

// Set by the CR that ends a command line: terminals that end lines with
// CR LF send the LF right after it, and that LF is dropped, whether it comes
// while dialling (where a key aborts) or after CONNECT (where it would be data)
static uint8_t eat_lf;

// Waits for OK (returns 1) or ERROR / FAIL (returns 0), at most t ms. A key
// from the Tiki aborts if abort is set (returns 0).
static uint8_t wait_ok(uint16_t t, uint8_t abort)
{
    uint16_t t0 = ms();
    while (since(t0) < t) {
        esp_poll();
        if (ev_ok) return 1;
        if (ev_error) return 0;
        if (abort && (ST & ST_TIKI_IN)) {   // a key aborts
            if (!(eat_lf && (TIKI & 0x7F) == 10)) return 0;
            eat_lf = 0;                     // the LF after the command's CR
        }
    }
    return 0;
}

// Lets a send or a passive fetch under way finish, so the next command's
// OK is its own
static void send_pump(void);
static void rd_pump(void);
static void esp_idle(void)
{
    uint16_t t = ms();
    while ((sp_state || rd_state) && since(t) < 10000) {
        esp_poll();
        send_pump();
        rd_pump();
    }
    sp_state = 0;
    rd_state = 0;
}

static uint8_t esp_cmd(const char *s, uint16_t t)
{
    esp_idle();
    clear_events();
    esp_puts(s);
    esp_puts("\r\n");
    return wait_ok(t, 0);
}

static void esp_setup(void)
{
    uint8_t i;
    esp_ready = 0;
    for (i = 0; i < 3; i++)
        if (esp_cmd("AT", 1000)) break;
    if (i == 3) return;
    esp_cmd("ATE0", 1000);
    esp_cmd("AT+CIPMUX=0", 1000);
    esp_cmd("AT+CIPMODE=0", 1000);
    passive = esp_cmd("AT+CIPRECVMODE=1", 1000);
    esp_ready = 1;
}

// ---------------------------------------------------------------------------
// Connections
// ---------------------------------------------------------------------------
static void hang_up(void)
{
    online = 0;
    if (connected) {
        esp_cmd("AT+CIPCLOSE", 5000);
        connected = 0;
    }
    sendlen = 0;
    sp_state = 0;
    pend_len = 0;
    rx_avail = 0;
    ev_closed = 0;
    update_dcd();
}

static uint8_t is_space(char c) { return c == ' ' || c == '\t'; }

// ATD: the rest of the line is host[:port] (or "host port"); default 23
static uint8_t dial(char *p)
{
    char *host;
    uint16_t port = 23;
    uint8_t i;

    // ATDT / ATDP
    if (*p == 'T' || *p == 't' || *p == 'P' || *p == 'p') p++;
    while (is_space(*p)) p++;
    host = p;
    while (*p && *p != ':' && !is_space(*p)) p++;
    if (p == host) return R_ERROR;
    if (*p) {
        *p++ = 0;
        while (is_space(*p) || *p == ':') p++;
        if (*p >= '0' && *p <= '9') {
            port = 0;
            while (*p >= '0' && *p <= '9') port = port * 10 + (*p++ - '0');
        }
    }

    if (connected) hang_up();
    if (!esp_ready) esp_setup();
    if (!esp_ready) return R_ERROR;
    esp_cmd("AT+CIPCLOSE", 1000);           // in case one is still open
    for (i = 0; i < 32; i++) tn_done[i] = 0;
    rx_avail = 0;
    tn_state = 0;
    sendlen = 0;
    sp_state = 0;
    pend_len = 0;

    clear_events();
    ev_closed = 0;
    esp_puts("AT+CIPSTART=\"TCP\",\"");
    esp_puts(host);
    esp_puts("\",");
    esp_dec(port);
    esp_puts("\r\n");
    if (!wait_ok(20000, 1) || ev_closed) {
        esp_cmd("AT+CIPCLOSE", 1000);
        ev_closed = 0;
        return R_NO_CARRIER;
    }
    connected = 1;
    online = 1;
    update_dcd();
    return R_CONNECT;
}

// Sends what is collected in sendbuf, one AT+CIPSEND at a time
static void send_pump(void)
{
    uint8_t i;
    switch (sp_state) {
    case 0:
        if (!connected || sendlen == 0 || rd_state) return;
        if (sendlen < SEND_MAX && since(send_last) < 20) return;
        clear_events();
        esp_puts("AT+CIPSEND=");
        esp_dec(sendlen);
        esp_puts("\r\n");
        sp_state = 1;
        sp_time = ms();
        return;
    case 1:
        if (ev_prompt) {
            for (i = 0; i < sendlen; i++) esp_put(sendbuf[i]);
            sp_state = 2;
            sp_time = ms();
        } else if (ev_error || since(sp_time) > 5000) {
            send_done();
        }
        return;
    default:
        if (ev_sendok || ev_sendfail || ev_error || since(sp_time) > 10000)
            send_done();
        return;
    }
}

// Passive receive: fetches what the ESP holds, RD_MAX bytes at a time, while
// online and the Tiki has room. After a fetch that brought data it asks
// again, until the ESP has nothing left (an empty answer or ERROR).
static void rd_pump(void)
{
    if (rd_state) {
        if (ev_ok || ev_error || (p_state == 0 && since(rd_time) > 5000)) {
            if (ev_ok && rd_got) rx_avail = 1;
            rd_state = 0;
        }
        return;
    }
    if (!passive || !connected || !online || !rx_avail || sp_state || p_state)
        return;
    if (!(ST & ST_TIKI_ROOM)) return;
    rx_avail = 0;
    rd_got = 0;
    clear_events();
    esp_puts("AT+CIPRECVDATA=");
    esp_dec(RD_MAX);
    esp_puts("\r\n");
    rd_state = 1;
    rd_time = ms();
}

// ---------------------------------------------------------------------------
// Commands
// ---------------------------------------------------------------------------
static char cmd[82];
static uint8_t cmd_len;
static char last_cmd[82];

static char up(char c) { return (c >= 'a' && c <= 'z') ? c - 32 : c; }

static uint8_t num(char **pp)
{
    uint8_t v = 0;
    while (**pp >= '0' && **pp <= '9') v = v * 10 + (*(*pp)++ - '0');
    return v;
}

// AT+...: passed on to the ESP; its answer goes to the Tiki
static void esp_passthrough(const char *p)
{
    uint8_t ok;
    if (!esp_ready) esp_setup();
    tiki_put(sreg[4]);          // LF after the echoed CR
    esp_idle();
    clear_events();
    fwd_lines = 1;
    esp_puts("AT");
    esp_puts(p);
    esp_puts("\r\n");
    ok = wait_ok(20000, 0);
    fwd_lines = 0;
    if (!ok && !ev_error) result(R_ERROR);  // no answer at all
}

static void run(char *p)
{
    uint8_t r = R_OK, v;
    char c;

    while ((c = up(*p)) != 0) {
        p++;
        switch (c) {
        case ' ':
            break;
        case 'D':
            result(dial(p));
            return;
        case '+':
            esp_passthrough(p - 1);
            return;
        case 'E': echo = num(&p) ? 1 : 0; break;
        case 'V': verbose = num(&p) ? 1 : 0; break;
        case 'Q': quiet = num(&p) ? 1 : 0; break;
        case 'H':
            (void)num(&p);
            hang_up();
            break;
        case 'O':
            (void)num(&p);
            if (!connected) { r = R_NO_CARRIER; goto done; }
            online = 1;
            result(R_CONNECT);
            return;
        case 'Z':
            (void)num(&p);
            hang_up();
            defaults();
            update_dcd();
            break;
        case 'I':
            (void)num(&p);
            tiki_crlf();
            tiki_puts("TIKI-100 Wi-Fi modem, core v" CORE_VERSION);
            tiki_crlf();
            tiki_puts(passive ? "ESP AT, passive receive" : "ESP AT");
            tiki_crlf();
            break;
        case 'S':
            v = num(&p);
            if (*p == '=') {
                p++;
                if (v < 16) sreg[v] = num(&p);
                else (void)num(&p);
            } else if (*p == '?') {
                p++;
                tiki_crlf();
                tiki_dec(v < 16 ? sreg[v] : 0);
                tiki_crlf();
            }
            break;
        case '&':
            c = up(*p);
            if (c) p++;
            v = num(&p);
            if (c == 'F') { defaults(); update_dcd(); }
            else if (c == 'C') { dcd_mode = v ? 1 : 0; update_dcd(); }
            else if (c == 'D') dtr_mode = v;
            break;
        case 'N':                           // NET0 / NET1: telnet off / on
            if (up(p[0]) == 'E' && up(p[1]) == 'T') {
                p += 2;
                telnet = num(&p) ? 1 : 0;
            } else {
                (void)num(&p);
            }
            break;
        case 'B': case 'C': case 'L': case 'M': case 'P': case 'T':
        case 'W': case 'X': case 'Y':
            (void)num(&p);                  // accepted, no effect
            break;
        default:                            // A (answer) and the rest
            r = R_ERROR;
            goto done;
        }
    }
done:
    result(r);
}

// runs the line in cmd if it is an AT command
static void run_line(void)
{
    char *p = cmd;
    while (is_space(*p)) p++;
    if (up(p[0]) == 'A' && up(p[1]) == 'T') run(p + 2);
}

// a whole line typed in command mode
static void command_line(void)
{
    uint8_t i;
    cmd[cmd_len] = 0;
    for (i = 0; i <= cmd_len; i++) last_cmd[i] = cmd[i];
    run_line();
}

static void command_input(void)
{
    uint8_t c;
    if (!(ST & ST_TIKI_IN)) return;
    c = TIKI & 0x7F;
    if (eat_lf) {
        eat_lf = 0;
        if (c == 10) return;
    }
    if (c == sreg[3]) {
        if (echo) tiki_put(c);
        eat_lf = 1;
        command_line();
        cmd_len = 0;
        return;
    }
    if (c == sreg[5] || c == 127) {
        if (cmd_len) {
            cmd_len--;
            if (echo) { tiki_put(8); tiki_put(' '); tiki_put(8); }
        }
        return;
    }
    if (c < ' ') return;
    if (echo) tiki_put(c);
    if (c == '/' && cmd_len == 1 && up(cmd[0]) == 'A') {   // A/: repeat
        uint8_t i;
        if (echo) tiki_put(sreg[3]);
        for (i = 0; i < sizeof cmd; i++) cmd[i] = last_cmd[i];
        cmd_len = 0;
        run_line();
        return;
    }
    if (cmd_len < sizeof cmd - 1) cmd[cmd_len++] = c;
}

// --- data mode: Tiki -> the other end, and the +++ escape ---------------------
static uint8_t plus_count;
static uint16_t last_key;

static void online_input(void)
{
    uint8_t c;
    uint16_t guard = (uint16_t)sreg[12] * 20;

    // escape: guard time, three escape characters, guard time
    if (plus_count == 3 && since(last_key) >= guard) {
        plus_count = 0;
        online = 0;
        result(R_OK);
        return;
    }
    if (sp_state != 0 || sendlen > SEND_MAX - 2) return;
    if (!(ST & ST_TIKI_IN)) return;
    c = TIKI;
    if (eat_lf) {
        eat_lf = 0;
        if ((c & 0x7F) == 10) return;
    }
    if (c == sreg[2]) {
        if (plus_count == 0 ? since(last_key) >= guard : plus_count < 3)
            plus_count++;
        else
            plus_count = 0;
    } else {
        plus_count = 0;
    }
    last_key = ms();
    if (telnet && c == IAC) send_add(IAC);
    send_add(c);
    if (telnet && c == 13) send_add(0);     // CR NUL, as telnet wants
}

// ---------------------------------------------------------------------------
void main(void)
{
    uint8_t dtr_was = 0;

    defaults();
    update_dcd();
    esp_setup();

    for (;;) {
        esp_poll();

        // the other end hung up
        if (ev_closed) {
            ev_closed = 0;
            if (connected) {
                connected = 0;
                online = 0;
                sendlen = 0;
                sp_state = 0;
                pend_len = 0;
                rd_state = 0;
                rx_avail = 0;
                update_dcd();
                result(R_NO_CARRIER);
            }
        }

        // DTR dropped
        if (ST & ST_DTR) {
            dtr_was = 1;
        } else if (dtr_was) {
            dtr_was = 0;
            if (dtr_mode == 2 && connected) {
                hang_up();
                result(R_NO_CARRIER);
            } else if (dtr_mode == 1 && online) {
                online = 0;
                result(R_OK);
            }
        }

        if (online) online_input();
        else command_input();
        send_pump();
        rd_pump();
    }
}
