/*
 * TG_U2_DTMF_Decoder_221847989.c   -   DTMF RECEIVER  (U2, ATmega328P @ 16 MHz)
 * SPR307B Signal Processing  -  Student 221847989  -  Maelane TG  -  Initials TG
 *
 * ===========================================================================
 *  WIRING (as drawn in "Maelane TG 221847989 DTMF.pdsprj", every link is a real wire)
 *
 *   ADC6  <- U5  LOW-group  MFB band-pass  R13 10k, R14 620, R15 15k,
 *                C6 = C7 = 68n   ->  f0  791 Hz, Q 2.5, gain 0.75
 *   ADC7  <- U6  HIGH-group MFB band-pass  R16 10k, R17 820, R18 15k,
 *                C8 = C9 = 33n   ->  f0 1430 Hz, Q 2.2, gain 0.75
 *            Both filters are fed by the noisy LINE from U4 and sit on the
 *            2.5 V reference R19/R20/C10. These two wires are the ONLY link
 *            from the transmitter - no key value is ever passed digitally.
 *   AVCC  -> +5 V (ADC reference)
 *
 *   LCD1 LM016L, 4-bit, RW to GND:
 *        RS -> PB0   E -> PB1   D4 -> PB2   D5 -> PB3   D6 -> PB4   D7 -> PB5
 *   PD1 / TXD -> virtual terminal RXD, 9600 8N1
 *   PC5 -> LS1 sounder (software tone from the 19.2 kHz sampling tick), other leg to GND
 * ---------------------------------------------------------------------------
 *  SAMPLING
 *   Timer0 CTC at 19 230.8 Hz. Each tick reads the last conversion, swaps the
 *   multiplexer ADC6 <-> ADC7 and starts the next one, so each filter output
 *   is sampled on an exact grid of fs = 9615.4 Hz. Samples go into a double
 *   buffer: one frame (N = 240 per group, 25 ms) fills while the previous
 *   one is analysed.
 *
 *  DETECTION  (Goertzel, 16-bit state, Q14 coefficients)
 *   ADC6 frame -> 697 770 852 941 Hz        ADC7 frame -> 1209 1336 1477 1633 Hz
 *   q[n] = x[n] + k*q[n-1] - q[n-2],  k = 2cos(2*pi*f/fs)
 *   P    = q1^2 + q2^2 - k*q1*q2      ( = |X(f)|^2 )
 *   A frame is a valid tone pair only if, in BOTH groups,
 *     (a) the strongest tone is above an absolute floor,
 *     (b) it is at least 6 dB above the runner-up of its group,
 *     (c) it stands CFAR_K times above the noise expected in one bin,
 *   and the two groups are within +/-13 dB of each other (twist).
 *   A key is accepted after 2 agreeing frames and released after 3 bad ones
 *   (75 ms), so a short noise dip inside a held tone never repeats the key.
 *
 *  SNR
 *   For each group: signal = power of the detected low AND high tone in that
 *   filter output, noise = everything else in the frame (mean removed).
 *     SNR = 10 log10( (S6 + S7) / (N6 + N7) )
 *   It follows the RV1 noise potentiometer directly - nothing is assumed.
 *
 *  MESSAGE BUFFERING AND DISPLAY
 *   Every key is decoded and STORED. While keys arrive:
 *     LCD line 1  LAST KEY: 9 N=09   the last key received, keys stored
 *     LCD line 2  852+1477  +23dB    its measured tone pair and SNR
 *     Terminal    [09] KEY 9  852 + 1477 Hz  SNR +23 dB  AWGN noise 12.3 mV
 *                 tone 85.0 mV, then the digits typed so far
 *   The # key ends the message. Then the LCD shows the whole message
 *   (RX:221847989 / STUDENT OK +23dB) and the terminal prints a report:
 *   every digit with its LOW and HIGH frequency, SNR, noise and tone level,
 *   then the mean / min / max SNR and the mean AWGN noise.
 *   The next key after that starts a new message.  * clears the store.
 *   Noise and tone levels are rms values at the two band-pass outputs
 *   (19.53 mV per ADC unit), so they follow the RV1 noise setting.
 *
 *  STUDENT ID
 *   A DTMF keypad has no T or G key, so the initials use the letter keys:
 *   T = key A,  G = key B. Every display shows them as the letters T and G.
 *   ID keys: 2 2 1 8 4 7 9 8 9 A B, then #. On a match the terminal prints
 *   MATCH and the sounder plays a chime. Typing 221847989 by hand then #
 *   is also recognised.
 * ===========================================================================
 */

#define F_CPU 16000000UL

#include <avr/io.h>
#include <avr/interrupt.h>
#include <avr/pgmspace.h>
#include <util/delay.h>
#include <stdint.h>
#include <math.h>
#include <string.h>

#define N_FRAME     240u
#define NO_KEY      0xFFu

#define P_FLOOR     230400.0f   /* (N*A/2)^2 for A = 4 units (78 mV)     */
#define DOMINANCE   4.0f        /* winner >= 4x runner-up power (6 dB)   */
#define CFAR_K      10.0f       /* winner >= K * expected noise per bin  */
#define TWIST_MAX   20.0f       /* group powers within 13 dB             */

#define LCD_RS   PB0
#define LCD_E    PB1
#define LCD_DATA 0x3Cu          /* PB2..PB5 = D4..D7 */
#define SND_PIN  PC5            /* LS1, toggled by the sampling ISR */

static const char STUDENT[] = "221847989";
static const char ID_KEYS[] = "221847989AB";          /* T on key A, G on key B */
#define ID_LEN 11u

static const char KEYMAP[4][4] = {
    { '1', '2', '3', 'A' },      /*  697 Hz */
    { '4', '5', '6', 'B' },      /*  770 Hz */
    { '7', '8', '9', 'C' },      /*  852 Hz */
    { '*', '0', '#', 'D' }       /*  941 Hz */
};
static const uint16_t F_LOW[4]  = {  697u,  770u,  852u,  941u };
static const uint16_t F_HIGH[4] = { 1209u, 1336u, 1477u, 1633u };

/* k = 2cos(2*pi*f/9615.38) in Q14 */
static const int16_t K_LOW[4]  = { 29428, 28707, 27819, 26766 };
static const int16_t K_HIGH[4] = { 23063, 21054, 18655, 15816 };


/* =====================================================================
 *  UART  (interrupt driven, so printing never stalls the detector)
 * ===================================================================== */
#define TXQ 256u
static volatile char    txq[TXQ];
static volatile uint8_t tx_head, tx_tail;

ISR(USART_UDRE_vect)
{
    if (tx_head == tx_tail) { UCSR0B &= (uint8_t)~_BV(UDRIE0); return; }
    UDR0 = txq[tx_tail];
    tx_tail = (uint8_t)((tx_tail + 1u) & (TXQ - 1u));
}

static void uart_putc(char c)
{
    uint8_t next = (uint8_t)((tx_head + 1u) & (TXQ - 1u));
    while (next == tx_tail) { }              /* only waits at start-up */
    txq[tx_head] = c;
    tx_head = next;
    UCSR0B |= _BV(UDRIE0);
}

static void uart_puts(const char *s)   { while (*s) uart_putc(*s++); }
static void uart_puts_P(const char *s) { char c; while ((c = (char)pgm_read_byte(s++))) uart_putc(c); }
#define TX(s) uart_puts_P(PSTR(s))

static void uart_init(void)
{
    UCSR0A = _BV(U2X0);
    UBRR0  = 207u;                           /* 9600 baud at 16 MHz, U2X */
    UCSR0B = _BV(TXEN0);
    UCSR0C = _BV(UCSZ01) | _BV(UCSZ00);      /* 8N1 */
}


/* =====================================================================
 *  LM016L, 4-bit: RS PB0, E PB1, D4..D7 PB2..PB5
 * ===================================================================== */
static void lcd_nibble(uint8_t n)
{
    PORTB = (uint8_t)((PORTB & (uint8_t)~LCD_DATA) | (uint8_t)((n & 0x0Fu) << 2));
    PORTB |= _BV(LCD_E);
    _delay_us(1);
    PORTB &= (uint8_t)~_BV(LCD_E);
    _delay_us(1);
}

static void lcd_byte(uint8_t b, uint8_t rs)
{
    if (rs) PORTB |= _BV(LCD_RS); else PORTB &= (uint8_t)~_BV(LCD_RS);
    lcd_nibble((uint8_t)(b >> 4));
    lcd_nibble(b);
    _delay_us(45);
}

static void lcd_line(uint8_t row, const char *s)       /* always 16 chars */
{
    uint8_t i;
    lcd_byte(row ? 0xC0u : 0x80u, 0);
    for (i = 0; i < 16u; i++) lcd_byte((uint8_t)(*s ? *s++ : ' '), 1);
}

static void lcd_line_P(uint8_t row, const char *s)
{
    char b[17];
    uint8_t i;
    for (i = 0; i < 16u; i++) { b[i] = (char)pgm_read_byte(s + i); if (!b[i]) break; }
    b[i] = 0;
    lcd_line(row, b);
}

static void lcd_init(void)
{
    _delay_ms(40);
    PORTB &= (uint8_t)~(_BV(LCD_RS) | _BV(LCD_E));
    lcd_nibble(0x03); _delay_ms(5);
    lcd_nibble(0x03); _delay_ms(1);
    lcd_nibble(0x03); _delay_ms(1);
    lcd_nibble(0x02); _delay_ms(1);
    lcd_byte(0x28, 0);                       /* 4-bit, 2 lines   */
    lcd_byte(0x0C, 0);                       /* on, no cursor    */
    lcd_byte(0x06, 0);                       /* auto increment   */
    lcd_byte(0x01, 0); _delay_ms(2);         /* clear            */
}


/* =====================================================================
 *  Sounder LS1 on PC5: toggled by the sampling ISR (52 us ticks).
 *  A short melody is stepped once per frame (25 ms).
 * ===================================================================== */
static const uint16_t *snd_ocr;
static const uint8_t  *snd_len;
static uint8_t snd_n, snd_i, snd_left;

static const uint16_t BEEP_OCR[1]  = { 4u };                     /* 2.4 kHz      */
static const uint8_t  BEEP_LEN[1]  = { 4u };                   /* 100 ms       */
static const uint16_t CHIME_OCR[4] = { 6u, 5u, 4u, 3u };   /* 1.6 1.9 2.4 3.2 kHz */
static const uint8_t  CHIME_LEN[4] = { 5u, 5u, 5u, 10u };

static volatile uint8_t snd_div, snd_cnt;   /* half period in 52 us ticks */

static void snd_tone(uint16_t div) { snd_cnt = 0; snd_div = (uint8_t)div; }

static void snd_stop(void) { snd_div = 0; PORTC &= (uint8_t)~_BV(SND_PIN); }

static void snd_play(const uint16_t *o, const uint8_t *l, uint8_t n)
{
    snd_ocr = o; snd_len = l; snd_n = n; snd_i = 0;
    snd_left = l[0];
    snd_tone(o[0]);
}

static void snd_frame(void)                  /* call once per frame */
{
    if (!snd_n) return;
    if (snd_left) snd_left--;
    if (snd_left) return;
    if (++snd_i >= snd_n) { snd_n = 0; snd_stop(); return; }
    snd_left = snd_len[snd_i];
    snd_tone(snd_ocr[snd_i]);
}


/* =====================================================================
 *  Sampling: Timer0 compare at 19230.8 Hz, ADC6 / ADC7 alternate
 * ===================================================================== */
static volatile int8_t  g_buf[2][2][N_FRAME];   /* [bank][group][n] */
static volatile uint8_t g_bank, g_ch;
static volatile uint16_t g_idx;
static volatile uint8_t g_full = 0xFFu;

ISR(TIMER0_COMPA_vect)
{
    int16_t v = (int16_t)ADC - 512;           /* conversion started last tick */
    uint8_t c = g_ch;

    if (snd_div && ++snd_cnt >= snd_div) { snd_cnt = 0; PORTC ^= _BV(SND_PIN); }

    g_ch = (uint8_t)(c ^ 1u);
    ADMUX  = (uint8_t)(_BV(REFS0) | (6u + g_ch));
    ADCSRA |= _BV(ADSC);

    v >>= 2;                                   /* 19.5 mV per unit */
    if (v > 127) v = 127;
    if (v < -127) v = -127;
    g_buf[g_bank][c][g_idx] = (int8_t)v;

    if (c) {
        if (++g_idx >= N_FRAME) {
            g_idx  = 0;
            g_full = g_bank;
            g_bank ^= 1u;
        }
    }
}


/* =====================================================================
 *  Goertzel  (16-bit state: a whole frame of both groups is analysed in
 *  about 8 ms, well inside the 25 ms frame, so no frame is ever skipped)
 *
 *  The state is kept modulo 2^16. Every step is an exact add/subtract
 *  mod 2^16, so the result is exact as long as the true state fits in
 *  16 bits (|q| < 32768 needs a tone below ~110 units = 2.1 V at the ADC;
 *  the filter outputs stay well under 1 V).
 * ===================================================================== */
static inline int16_t kq(int16_t k, int16_t q)        /* (k*q) >> 14, mod 2^16 */
{
    int32_t p = (int32_t)k * q;
    return (int16_t)(((uint32_t)p << 2) >> 16);
}

static float bin_power(int16_t q1, int16_t q2, int16_t k)
{
    float a = (float)q1, b = (float)q2;
    return a * a + b * b - ((float)k * (1.0f / 16384.0f)) * a * b;
}

/* four resonators over one group frame, plus sum and sum of squares */
static void goertzel4(const int8_t *x, const int16_t *k, float *p,
                      int32_t *sum, int32_t *sumsq)
{
    int16_t a1 = 0, a2 = 0, b1 = 0, b2 = 0, c1 = 0, c2 = 0, d1 = 0, d2 = 0, t;
    int32_t s = 0, ss = 0;
    const int16_t k0 = k[0], k1 = k[1], k2 = k[2], k3 = k[3];
    uint16_t n;

    for (n = 0; n < N_FRAME; n++) {
        int16_t v = x[n];
        s  += v;
        ss += (int16_t)(v * v);
        t = (int16_t)(v + kq(k0, a1) - a2);  a2 = a1;  a1 = t;
        t = (int16_t)(v + kq(k1, b1) - b2);  b2 = b1;  b1 = t;
        t = (int16_t)(v + kq(k2, c1) - c2);  c2 = c1;  c1 = t;
        t = (int16_t)(v + kq(k3, d1) - d2);  d2 = d1;  d1 = t;
    }
    p[0] = bin_power(a1, a2, k0);
    p[1] = bin_power(b1, b2, k1);
    p[2] = bin_power(c1, c2, k2);
    p[3] = bin_power(d1, d2, k3);
    *sum = s; *sumsq = ss;
}

static float goertzel1(const int8_t *x, int16_t k)
{
    int16_t a1 = 0, a2 = 0, t;
    uint16_t n;
    for (n = 0; n < N_FRAME; n++) {
        t = (int16_t)(x[n] + kq(k, a1) - a2);  a2 = a1;  a1 = t;
    }
    return bin_power(a1, a2, k);
}

static uint8_t best_of(const float *p, float *best, float *second)
{
    uint8_t i, w = 0;
    float b = p[0], s = 0.0f;
    for (i = 1; i < 4u; i++) {
        if (p[i] > b) { s = b; b = p[i]; w = i; }
        else if (p[i] > s) s = p[i];
    }
    *best = b; *second = s;
    return w;
}


/* =====================================================================
 *  Text helpers
 * ===================================================================== */
static char shown_as(char k)                  /* key A carries T, key B carries G */
{
    if (k == 'A') return 'T';
    if (k == 'B') return 'G';
    return k;
}

static char *put_u(char *d, uint16_t v, uint8_t width)
{
    char t[6];
    uint8_t n = 0;
    do { t[n++] = (char)('0' + v % 10u); v /= 10u; } while (v);
    while (width > n) { *d++ = ' '; width--; }
    while (n) *d++ = t[--n];
    return d;
}

static char *put_snr(char *d, int8_t s)      /* " +5", "+18", "-12" */
{
    uint8_t m = (uint8_t)(s < 0 ? -s : s);
    if (m < 10u) *d++ = ' ';
    *d++ = (s < 0) ? '-' : '+';
    return put_u(d, m, 1);
}

static int8_t snr_clip(float db)
{
    if (db > 99.0f)  return 99;
    if (db < -99.0f) return -99;
    return (int8_t)(db < 0 ? db - 0.5f : db + 0.5f);
}


/* =====================================================================
 *  Received message and display
 * ===================================================================== */
#define MSG_MAX       16u
#define MV10_PER_UNIT 195.3f            /* 0.1 mV per ADC unit (19.53 mV) */

static char     msg[MSG_MAX];
static uint8_t  msg_key[MSG_MAX];       /* row*4+col of every stored key   */
static int8_t   msg_snr[MSG_MAX];
static uint16_t msg_noise[MSG_MAX];     /* noise rms at filter outputs, 0.1 mV */
static uint16_t msg_tone[MSG_MAX];      /* tone  rms at filter outputs, 0.1 mV */
static uint8_t  msg_len;
static uint8_t  key_count;
static uint8_t  done;                   /* # has shown the message */

/* mean-square (ADC units^2) -> rms in 0.1 mV */
static uint16_t mv10(float p)
{
    float v = sqrtf(p) * MV10_PER_UNIT;
    return (uint16_t)(v > 60000.0f ? 60000.0f : v + 0.5f);
}

static char *put_dec1(char *d, uint16_t v10, uint8_t width)   /* 123 -> "12.3" */
{
    d = put_u(d, (uint16_t)(v10 / 10u), (uint8_t)(width > 2u ? width - 2u : 1u));
    *d++ = '.';
    *d++ = (char)('0' + v10 % 10u);
    return d;
}

static char *put_sp(char *d, uint8_t n)
{
    while (n--) *d++ = ' ';
    return d;
}

/* line 1 while keys arrive: the LAST key received and how many are stored */
static void show_last(char k)
{
    char l[17], *p = l;
    const char *s = "LAST KEY: ";
    while (*s) *p++ = *s++;
    *p++ = shown_as(k);
    *p++ = ' '; *p++ = 'N'; *p++ = '=';
    p = put_u(p, msg_len, 2);
    *p = 0;
    lcd_line(0, l);
}

/* line 2 while keys arrive: the tone pair actually measured and its SNR */
static void show_tone_line(uint8_t row, uint8_t col, int8_t snr)
{
    char l[17], *p = l;
    p = put_u(p, F_LOW[row], 3);
    *p++ = '+';
    p = put_u(p, F_HIGH[col], 4);
    *p++ = ' ';
    p = put_snr(p, snr);
    *p++ = 'd'; *p++ = 'B'; *p = 0;
    lcd_line(1, l);
}

/* terminal: one line for every key as it is decoded */
static void print_key(char key, uint8_t row, uint8_t col, int8_t snr,
                      uint16_t n10, uint16_t s10)
{
    char l[24], *p = l;
    *p++ = '[';
    p = put_u(p, key_count, 2);
    if (key_count < 10u) l[1] = '0';
    *p++ = ']'; *p++ = ' '; *p = 0;
    uart_puts(l);
    TX("KEY ");
    uart_putc(shown_as(key));
    p = l;
    *p++ = ' '; *p++ = ' ';
    p = put_u(p, F_LOW[row], 3);
    *p++ = ' '; *p++ = '+'; *p++ = ' ';
    p = put_u(p, F_HIGH[col], 4);
    *p = 0;
    uart_puts(l);
    TX(" Hz   SNR ");
    p = put_snr(l, snr); *p = 0; uart_puts(l);
    TX(" dB   AWGN noise ");
    p = put_dec1(l, n10, 1); *p = 0; uart_puts(l);
    TX(" mV   tone ");
    p = put_dec1(l, s10, 1); *p = 0; uart_puts(l);
    TX(" mV\r\n");
}

/* terminal: the digits received so far */
static void print_typed(void)
{
    uint8_t i;
    TX("     typed so far: ");
    for (i = 0; i < msg_len; i++) uart_putc(shown_as(msg[i]));
    TX("\r\n");
}

static uint8_t id_received(void)            /* 221847989 + T G */
{
    uint8_t i;
    if (msg_len != ID_LEN) return 0;
    for (i = 0; i < ID_LEN; i++)
        if (msg[i] != ID_KEYS[i]) return 0;
    return 1;
}

static uint8_t student_received(void)       /* 221847989 typed by hand */
{
    uint8_t i;
    if (msg_len != 9u) return 0;
    for (i = 0; i < 9u; i++)
        if (msg[i] != STUDENT[i]) return 0;
    return 1;
}

/* # received: the whole message at once, with the full report */
static void show_message(void)
{
    char l[64], *p;
    uint8_t i, start = (uint8_t)(msg_len > 13u ? msg_len - 13u : 0u), j = 3;
    int8_t mean = 0, smin = 99, smax = -99;
    uint16_t nmean = 0, tmean = 0;

    l[0] = 'R'; l[1] = 'X'; l[2] = ':';
    for (i = start; i < msg_len; i++) l[j++] = shown_as(msg[i]);
    l[j] = 0;
    lcd_line(0, l);

    if (msg_len) {
        int16_t ssum = 0;
        uint32_t nsum = 0, tsum = 0;
        for (i = 0; i < msg_len; i++) {
            ssum += msg_snr[i];
            nsum += msg_noise[i];
            tsum += msg_tone[i];
            if (msg_snr[i] < smin) smin = msg_snr[i];
            if (msg_snr[i] > smax) smax = msg_snr[i];
        }
        mean  = (int8_t)(ssum / (int16_t)msg_len);
        nmean = (uint16_t)(nsum / msg_len);
        tmean = (uint16_t)(tsum / msg_len);
    }

    TX("----------------------------------------------------\r\n");
    TX(" # -> MESSAGE  ");
    for (i = 0; i < msg_len; i++) uart_putc(shown_as(msg[i]));
    TX("\r\n\r\n");
    TX(" No  Key   LOW      HIGH     SNR     Noise     Tone\r\n");
    TX("          (Hz)      (Hz)     (dB)    (mV)      (mV)\r\n");
    for (i = 0; i < msg_len; i++) {
        p = l;
        *p++ = ' ';
        p = put_u(p, (uint16_t)(i + 1u), 2);
        p = put_sp(p, 3);
        *p++ = shown_as(msg[i]);
        p = put_sp(p, 4);
        p = put_u(p, F_LOW[msg_key[i] >> 2], 3);
        p = put_sp(p, 6);
        p = put_u(p, F_HIGH[msg_key[i] & 3u], 4);
        p = put_sp(p, 5);
        p = put_snr(p, msg_snr[i]);
        p = put_sp(p, 5);
        p = put_dec1(p, msg_noise[i], 5);
        p = put_sp(p, 5);
        p = put_dec1(p, msg_tone[i], 5);
        *p++ = '\r'; *p++ = '\n'; *p = 0;
        uart_puts(l);
    }
    TX("\r\n");
    if (msg_len) {
        TX(" SNR  mean "); p = put_snr(l, mean); *p = 0; uart_puts(l);
        TX(" dB   min ");  p = put_snr(l, smin); *p = 0; uart_puts(l);
        TX(" dB   max ");  p = put_snr(l, smax); *p = 0; uart_puts(l);
        TX(" dB\r\n");
        TX(" AWGN noise mean "); p = put_dec1(l, nmean, 1); *p = 0; uart_puts(l);
        TX(" mV rms    tone mean "); p = put_dec1(l, tmean, 1); *p = 0; uart_puts(l);
        TX(" mV rms\r\n");
        TX(" (noise = all energy in the filter outputs except the two tones)\r\n");
    }
    TX(" fs 9615 Hz per group, N = 240 (25 ms), Goertzel 4 + 4 bins\r\n");

    if (id_received()) {
        const char *s = "TG ID OK ";
        p = l;
        while (*s) *p++ = *s++;
        p = put_snr(p, mean);
        *p++ = 'd'; *p++ = 'B'; *p = 0;
        lcd_line(1, l);
        TX(" ID 221847989 TG (Maelane)  *** MATCH ***\r\n");
        snd_play(CHIME_OCR, CHIME_LEN, 4u);
    } else if (student_received()) {
        const char *s = "STUDENT OK ";
        p = l;
        while (*s) *p++ = *s++;
        p = put_snr(p, mean);
        *p++ = 'd'; *p++ = 'B'; *p = 0;
        lcd_line(1, l);
        TX(" STUDENT NUMBER 221847989  *** MATCH ***\r\n");
        snd_play(CHIME_OCR, CHIME_LEN, 4u);
    } else if (!msg_len) {
        lcd_line_P(1, PSTR("NO KEYS STORED"));
    } else {
        p = put_u(l, msg_len, 1);
        p = (char *)(msg_len == 1u ? memcpy(p, " KEY RECEIVED", 14) : memcpy(p, " KEYS RECEIVED", 15));
        lcd_line(1, l);
        snd_play(BEEP_OCR, BEEP_LEN, 1u);
    }
    TX("----------------------------------------------------\r\n");
}

static void accept_key(char key, uint8_t row, uint8_t col, int8_t snr,
                       uint16_t n10, uint16_t s10)
{
    uint8_t i;
    if (++key_count > 99u) key_count = 1u;
    print_key(key, row, col, snr, n10, s10);
    if (key == '#') {                          /* # ends it: show it all */
        TX("     END of message\r\n");
        show_message();
        done = 1;
        return;
    }
    if (key == '*') {                          /* * clears the store */
        TX("     store cleared\r\n");
        msg_len = 0; done = 0;
        lcd_line_P(0, PSTR("RX: CLEARED"));
        show_tone_line(row, col, snr);
        snd_play(BEEP_OCR, BEEP_LEN, 1u);
        return;
    }
    if (done) { msg_len = 0; done = 0; }       /* a new message */
    if (msg_len == MSG_MAX) {
        for (i = 1; i < MSG_MAX; i++) {
            msg[i - 1u]       = msg[i];
            msg_key[i - 1u]   = msg_key[i];
            msg_snr[i - 1u]   = msg_snr[i];
            msg_noise[i - 1u] = msg_noise[i];
            msg_tone[i - 1u]  = msg_tone[i];
        }
        msg_len--;
    }
    msg[msg_len]       = key;
    msg_key[msg_len]   = (uint8_t)((row << 2) | col);
    msg_snr[msg_len]   = snr;
    msg_noise[msg_len] = n10;
    msg_tone[msg_len]  = s10;
    msg_len++;
    print_typed();
    show_last(key);                            /* line 1: last key        */
    show_tone_line(row, col, snr);             /* line 2: its frequencies */
    snd_play(BEEP_OCR, BEEP_LEN, 1u);
}

/* =====================================================================
 *  main
 * ===================================================================== */
int main(void)
{
    float pl[4], ph[4];
    uint8_t cand = NO_KEY, agree = 0, miss = 3, held = NO_KEY;
    uint8_t live = 0;
    float snr_acc = 0.0f, n_acc = 0.0f, s_acc = 0.0f;
    uint8_t snr_n = 0;

    DDRC  |= _BV(SND_PIN);
    PORTC &= (uint8_t)~_BV(SND_PIN);
    DDRB  |= (uint8_t)(_BV(LCD_RS) | _BV(LCD_E) | LCD_DATA);

    uart_init();
    lcd_init();
    sei();

    lcd_line_P(0, PSTR(" DTMF RECEIVER"));
    lcd_line_P(1, PSTR(" SPR307B  U2 RX"));

    TX("\r\n==============================================\r\n");
    TX("  SPR307B DTMF LINK  -  U2 RECEIVER\r\n");
    TX("  Maelane TG   Student 221847989\r\n");
    TX("  Initials on letter keys :  T = A   G = B\r\n");
    TX("  Type 221847989 then #  ->  full report here\r\n");
    TX("  LOW  group filter U5 -> ADC6\r\n");
    TX("  HIGH group filter U6 -> ADC7\r\n");
    TX("  Goertzel N=240, fs=9615 Hz per group\r\n");
    TX("==============================================\r\n");
    _delay_ms(900);

    {
        char l[17], *p = l;
        uint8_t i;
        *p++ = 'S'; *p++ = 'T'; *p++ = ':';
        for (i = 0; STUDENT[i]; i++) *p++ = STUDENT[i];
        *p++ = ' '; *p++ = 'T'; *p++ = 'G'; *p = 0;
        lcd_line(0, l);
    }
    lcd_line_P(1, PSTR("T=A G=B  #=SHOW"));
    TX("READY - press a key or SEND ID on U1\r\n");

    /* ADC: AVCC reference, clk/32 (500 kHz); Timer0 CTC 19230.8 Hz */
    ADMUX  = (uint8_t)(_BV(REFS0) | 6u);
    ADCSRA = _BV(ADEN) | _BV(ADPS2) | _BV(ADPS0);
    ADCSRA |= _BV(ADSC);
    g_ch = 0;
    TCCR0A = _BV(WGM01);
    OCR0A  = 103u;
    TIMSK0 = _BV(OCIE0A);
    TCCR0B = _BV(CS01);                   /* clk/8 -> 2 MHz / 104 */

    for (;;) {
        uint8_t b, row, col, valid;
        int32_t s6, ss6, s7, ss7;
        float best_l, sec_l, best_h, sec_h;
        float e6, e7, sig6, sig7, noise, nbin6, nbin7, snr_db = 0.0f;
        const int8_t *x6, *x7;

        while (g_full == 0xFFu) { }
        b = g_full;
        g_full = 0xFFu;
        x6 = (const int8_t *)g_buf[b][0];
        x7 = (const int8_t *)g_buf[b][1];

        goertzel4(x6, K_LOW,  pl, &s6, &ss6);
        goertzel4(x7, K_HIGH, ph, &s7, &ss7);
        row = best_of(pl, &best_l, &sec_l);
        col = best_of(ph, &best_h, &sec_h);

        /* mean-square of each filter output, DC removed */
        e6 = ((float)ss6 - (float)s6 * (float)s6 / N_FRAME) / N_FRAME;
        e7 = ((float)ss7 - (float)s7 * (float)s7 / N_FRAME) / N_FRAME;

        /* tone power in each output = detected low + detected high tone */
        sig6 = 2.0f * (best_l + goertzel1(x6, K_HIGH[col])) / ((float)N_FRAME * N_FRAME);
        sig7 = 2.0f * (best_h + goertzel1(x7, K_LOW[row]))  / ((float)N_FRAME * N_FRAME);
        if (sig6 > e6) sig6 = e6;
        if (sig7 > e7) sig7 = e7;
        noise = (e6 - sig6) + (e7 - sig7);
        if (noise < (sig6 + sig7) * 1.0e-4f) noise = (sig6 + sig7) * 1.0e-4f;
        if (noise < 1.0e-3f) noise = 1.0e-3f;
        snr_db = 10.0f * log10f((sig6 + sig7) / noise);

        /* expected noise power in one Goertzel bin: N * sigma^2 */
        nbin6 = (float)N_FRAME * (e6 - sig6);
        nbin7 = (float)N_FRAME * (e7 - sig7);

        valid = (uint8_t)(best_l >= P_FLOOR && best_h >= P_FLOOR &&
                          best_l >= DOMINANCE * sec_l && best_h >= DOMINANCE * sec_h &&
                          best_l >= CFAR_K * nbin6 && best_h >= CFAR_K * nbin7 &&
                          best_l <= TWIST_MAX * best_h && best_h <= TWIST_MAX * best_l);

        snd_frame();

        if (valid) {
            uint8_t key = (uint8_t)((row << 2) | col);
            miss = 0;
            if (key == cand) { if (agree < 250u) agree++; }
            else { cand = key; agree = 1; snr_acc = 0.0f; n_acc = 0.0f; s_acc = 0.0f; snr_n = 0; }
            snr_acc += snr_db; n_acc += noise; s_acc += sig6 + sig7; snr_n++;

            if (agree >= 2u && key != held) {
                held = key;
                live = 0;
                accept_key(KEYMAP[row][col], row, col, snr_clip(snr_acc / snr_n),
                           mv10(n_acc / snr_n), mv10(s_acc / snr_n));
            }
            else if (key == held && !snd_n && ++live >= 8u) {
                /* key still held: keep the SNR on line 2 live (RV1 moves) */
                live = 0;
                if (!done) show_tone_line(row, col, snr_clip(snr_db));
            }
        } else {
            cand = NO_KEY; agree = 0;
            if (miss < 250u) miss++;
            if (miss >= 3u) { held = NO_KEY; }   /* 75 ms of silence = released */
        }
    }
}