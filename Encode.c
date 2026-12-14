/*
 * TG_U1_DTMF_Encoder_221847989.c   -   DTMF TRANSMITTER  (U1, ATmega328P @ 16 MHz)
 * SPR307B Signal Processing  -  Student 221847989  -  Maelane TG  -  Initials TG
 *
 * ===========================================================================
 *  WIRING (as drawn in "Maelane TG 221847989 DTMF.pdsprj", every link is a real wire)
 *
 *   KEYPAD-HEX  row A -> PD3      column 1 -> PD7
 *               row B -> PD2      column 2 -> PD6
 *               row C -> PD1      column 3 -> PD5
 *               row D -> PD0      column 4 -> PD4
 *
 *   PB1 (OC1A) -> LOW-group : R1 2.2k / C1 47n / R2 10k / C2 15n  RC  -> scope A
 *   PB3 (OC2A) -> HIGH-group: R3 1.5k / C3 47n / R4 10k / C4 6.8n RC  -> scope B
 *   both       -> U3 summing amplifier (R5 R6 100k, R7 47k) = DTMF     -> scope C
 *   DTMF + noise (RV1 -> C5 -> R9) -> U4 adder (R8 R10 10k) = LINE    -> scope D
 *   U3/U4 non-inverting inputs sit on the 2.5 V reference R11/R12.
 *   PC5        <- SEND ID push button to GND (internal pull-up)
 *
 *   LCD2 LM016L (encoder display), 4-bit, RW to GND:
 *        RS -> PB0   E -> PB2   D4 -> PC0   D5 -> PC1   D6 -> PC2   D7 -> PC3
 *   LCD2 shows what U1 is sending: the key, the tone pair and, during
 *   SEND ID, the progress through the 13 keys.
 * ---------------------------------------------------------------------------
 *  TONES  -  low group: selective harmonic elimination (SHE), high group: square wave
 *   A plain square wave has a 3rd harmonic of 1/3 and a 5th of 1/5, which a
 *   2-pole RC cannot remove without also crushing the tone. Instead each
 *   quarter-cycle of the LOW tone carries four precisely placed switching angles
 *   (quarter-wave symmetric, 18 edges per period):
 *        low  group  10.21  17.42  33.45  38.46 deg
 *   The HIGH tone is a plain square wave made by Timer2 in CTC mode with no
 *   interrupt at all; its 3rd harmonic (3.6 kHz and up) lies far above the
 *   high-group band and is removed by the RC shaper and the U6 band-pass filter.
 *   b_n ~ 1 - 2cos(n a1) + 2cos(n a2) - 2cos(n a3) + 2cos(n a4); the angles were
 *   solved numerically so that the 3rd, 5th and 7th harmonics nearly vanish and
 *   what is left after the RC shaper (incl. the timer-tick rounding) is minimal.
 *   The tone itself passes the RC almost untouched:
 *        RC output  low group 1.45-1.75 V peak, high group 1.55-1.8 V peak,
 *        total harmonic distortion 1.6 %  ->  a clean sine on scope A and B.
 *
 *   Hardware does the edges: each timer runs free with "toggle OC pin on compare
 *   match", and the compare ISR only adds the next interval to OCR. The edge
 *   timing is therefore exact to one timer tick (no ISR jitter on the pin).
 *     LOW  group  Timer1  clk/8  = 2 MHz,   period 2869 2597 2347 2125 ticks
 *                                           -> 697.1  770.1  852.2  941.2 Hz
 *     HIGH group  Timer2  clk/32 = 500 kHz, CTC square wave (no interrupt), OCR2A 206 186 168 152
 *                                           -> 1207.7 1336.9 1479.3 1634.0 Hz
 *   Every tone is within 0.16 % of ITU-T Q.23 (limit 1.5 %).
 *
 *   Between tones both pins are released to Hi-Z. The RC nodes then settle on
 *   the 2.5 V virtual ground of U3, so the line sits quietly at mid-rail and
 *   the simulator has no edges to process while nobody presses a key.
 * ---------------------------------------------------------------------------
 *  KEYPAD
 *   Idle: all four columns are held LOW and the rows are read through the
 *   internal pull-ups. Nothing toggles until a row falls, which keeps the
 *   simulation fast. Only then are the columns walked to find the key.
 *   Every key is sent for at least TONE_MIN_MS, even for a very short click.
 *
 *  SEND ID  (button on PC5)
 *   Sends * (clears the receiver), the student number, the initials and #.
 *   A DTMF pad has no T or G key, so the initials use the letter keys:
 *        T -> key A,  G -> key B     message = * 2 2 1 8 4 7 9 8 9 A B #
 *   U2 stores every key without showing it; the # makes it show the whole
 *   message at once: "RX:221847989TG" / "TG ID OK".
 * ===========================================================================
 */

#define F_CPU 16000000UL

#include <avr/io.h>
#include <avr/interrupt.h>
#include <util/delay.h>
#include <stdint.h>

#define ROWS        0x0Fu       /* PD0..PD3 : keypad rows A..D     */
#define COLS        0xF0u       /* PD4..PD7 : keypad columns 1..4  */
#define BTN_ID      PC5
#define NO_KEY      0xFFu

#define LCD_RS      PB0         /* LCD2 RS                          */
#define LCD_E       PB2         /* LCD2 E                           */
#define LCD_DMASK   0x0Fu       /* PC0..PC3 = LCD2 D4..D7           */

#define TONE_MIN_MS 200u        /* shortest tone for a keypad press */
#define ID_TONE_MS  200u        /* SEND ID: tone length             */
#define ID_GAP_MS   150u        /* SEND ID: silence between digits  */
#define GAP_MS      120u        /* silence after a released key     */

/* Time between successive pin toggles, 18 per period (edges at 0, a1..a4,
   180-a4..180-a1, 180, ...), rounded to whole timer ticks.                  */
#define N_EDGE 18u
static const uint16_t IV_LOW[4][N_EDGE] = {                 /* Timer1 @ 2 MHz   */
    { 81, 58, 128, 39, 822, 40, 128, 57, 82, 81, 57, 128, 40, 822, 39, 128, 58, 81 },  /*  697 */
    { 74, 52, 115, 36, 744, 36, 116, 52, 74, 73, 52, 116, 36, 744, 36, 115, 52, 74 },  /*  770 */
    { 67, 47, 104, 33, 672, 32, 105, 47, 67, 66, 47, 105, 32, 672, 33, 104, 47, 67 },  /*  852 */
    { 60, 43,  94, 30, 608, 30,  95, 42, 61, 60, 42,  95, 30, 608, 30,  94, 43, 60 }   /*  941 */
};
/* HIGH tone: Timer2 in CTC mode toggles OC2A in hardware, no interrupt at all.
   f = 500 kHz / (2 (OCR2A + 1)):  1207.7  1336.9  1479.3  1634.0 Hz (< 0.2 %).
   The two-stage RC shaper turns the square wave into the HIGH sine.          */
static const uint8_t OCR_HIGH[4] = { 206u, 186u, 168u, 152u };

static const uint16_t *volatile lo_tab;
static volatile uint16_t lo_next;           /* OCR1A value of the next edge */
static volatile uint8_t  lo_i;

/* Key code = row*4 + column, in the standard DTMF layout:
       1 2 3 A / 4 5 6 B / 7 8 9 C / * 0 # D                          */
static const char ID_MSG[] = "*221847989AB#";   /* clear, 221847989 + T(A) G(B), show */
static const char LAYOUT[16] = { '1','2','3','A', '4','5','6','B',
                                 '7','8','9','C', '*','0','#','D' };


/* ------------------------------------------------------------------ tones */
/* The LOW tone pin has already toggled in hardware when this interrupt runs;
   it only has to load the time of the next edge before it arrives (shortest
   gap 30 ticks = 15 us). The HIGH tone needs no interrupt, so nothing else can
   delay this one.                                                            */
/* Timer1 is non-blocking from its first instruction, so the Timer2 edges (the
   tight 8-bit deadline) are never held up by it. If a Timer1 edge is still
   loaded too late (the timer has already passed it), the pin is toggled at
   once with a forced compare instead of waiting 33 ms for the 16-bit timer to
   wrap - that wrap was what made the 941 Hz row (* 0 # D) drop out.          */
ISR(TIMER1_COMPA_vect, ISR_NOBLOCK)
{
    uint8_t i = lo_i;
    uint16_t edge = lo_next;
    OCR1A = edge;                           /* critical: load next edge     */
    lo_next = (uint16_t)(edge + lo_tab[i]);
    lo_i = (uint8_t)((i + 1u < N_EDGE) ? i + 1u : 0u);
    if ((uint16_t)(TCNT1 - edge) < 0x8000u) {   /* edge already gone by     */
        TCCR1C = _BV(FOC1A);                    /* make it now              */
        i = lo_i;
        edge = lo_next;
        OCR1A = edge;
        lo_next = (uint16_t)(edge + lo_tab[i]);
        lo_i = (uint8_t)((i + 1u < N_EDGE) ? i + 1u : 0u);
    }
}

static void tone_off(void)
{
    TIMSK1 = 0; TIMSK2 = 0;
    TCCR1A = 0; TCCR1B = 0;                 /* OC1A released, clock stopped */
    TCCR2A = 0; TCCR2B = 0;                 /* OC2A released, clock stopped */
    DDRB  &= (uint8_t)~(_BV(PB1) | _BV(PB3));  /* both tone pins Hi-Z      */
    PORTB &= (uint8_t)~(_BV(PB1) | _BV(PB3));  /* no pull-ups              */
}

static void tone_on(uint8_t key)
{
    uint8_t row = (uint8_t)(key >> 2), col = (uint8_t)(key & 3u);
    const uint16_t *lt = IV_LOW[row];
    tone_off();
    lo_tab = lt;

    /* timers in normal (free-running) mode, toggle the OC pin on every match */
    TCNT1 = 0;
    OCR1A   = lt[0];                        /* first edge                   */
    lo_next = (uint16_t)(lt[0] + lt[1]);    /* second edge                  */
    lo_i    = 2;
    TCNT2 = 0;
    OCR2A = OCR_HIGH[col];                  /* CTC top = half period        */

    TCCR1A = _BV(COM1A0);
    TCCR2A = (uint8_t)(_BV(COM2A0) | _BV(WGM21));   /* CTC, toggle OC2A     */
    TIFR1  = _BV(OCF1A);
    TIMSK1 = _BV(OCIE1A);                   /* only the LOW tone interrupts */
    DDRB  |= (uint8_t)(_BV(PB1) | _BV(PB3));
    TCCR1B = _BV(CS11);                     /* clk/8  = 2 MHz   -> LOW tone  */
    TCCR2B = _BV(CS21) | _BV(CS20);         /* clk/32 = 500 kHz -> HIGH tone (hardware) */
}

static void wait_ms(uint16_t ms)
{
    while (ms--) _delay_ms(1);
}


/* ------------------------------------------------------------ LCD2 (4-bit)
   Only PB0, PB2 and PC0..PC3 are touched, so the tone pins PB1/PB3 and the
   SEND ID pull-up on PC5 are never disturbed. The timers keep making the
   tones by themselves while the LCD is being written.                      */
static const uint16_t F_LOW_NOM[4]  = {  697u,  770u,  852u,  941u };
static const uint16_t F_HIGH_NOM[4] = { 1209u, 1336u, 1477u, 1633u };

static void lcd_nibble(uint8_t n)
{
    PORTC = (uint8_t)((PORTC & (uint8_t)~LCD_DMASK) | (n & LCD_DMASK));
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

static char *put_u(char *d, uint16_t v, uint8_t width)
{
    char t[6];
    uint8_t n = 0;
    do { t[n++] = (char)('0' + v % 10u); v /= 10u; } while (v);
    while (width > n) { *d++ = ' '; width--; }
    while (n) *d++ = t[--n];
    return d;
}

/* line 2: key label and the tone pair being sent, e.g. "5 770+1336Hz" */
static void show_tone(const char *label, uint8_t key)
{
    char l[24], *p = l;
    while (*label) *p++ = *label++;
    *p++ = ' ';
    p = put_u(p, F_LOW_NOM[key >> 2], 3);
    *p++ = '+';
    p = put_u(p, F_HIGH_NOM[key & 3u], 4);
    *p++ = 'H'; *p++ = 'z'; *p = 0;
    lcd_line(1, l);
}

static void show_idle(void)
{
    lcd_line(0, "TX READY  PRESS");
    lcd_line(1, "TG 221847989");
}


/* ----------------------------------------------------------------- keypad */
static uint8_t rows_down(void)
{
    return (uint8_t)((~PIND) & ROWS);       /* bit set = row pulled low   */
}

/* Walk the columns once and return row*4+col, or NO_KEY. */
static uint8_t scan_keypad(void)
{
    uint8_t col, r, key = NO_KEY;

    for (col = 0; col < 4u && key == NO_KEY; col++) {
        PORTD = (uint8_t)((PORTD | COLS) & (uint8_t)~(1u << (7u - col)));
        _delay_us(60);
        r = rows_down();
        if (r) {
            uint8_t b = 0;
            while (!(r & 1u)) { r >>= 1; b++; }
            uint8_t row = (uint8_t)(3u - b);          /* A..D on PD3..PD0 */
            key = (uint8_t)((row << 2) | col);
        }
    }
    PORTD &= (uint8_t)~COLS;                /* back to idle: all columns low */
    _delay_us(60);
    return key;
}


/* ---------------------------------------------------------------- SEND ID */
static uint8_t key_code(char c)
{
    uint8_t i;
    for (i = 0; i < 16u; i++)
        if (LAYOUT[i] == c) return i;
    return NO_KEY;
}

static void send_id(void)
{
    const char *p;
    uint8_t n = 0;
    for (p = ID_MSG; *p; p++) {
        uint8_t k = key_code(*p);
        char lbl[5], *q = lbl;
        char l[17], *d = l;
        const char *s = "SENDING ID ";

        tone_on(k);                         /* tone first, display after   */
        n++;
        if (*p == 'A')      { *q++ = 'A'; *q++ = '('; *q++ = 'T'; *q++ = ')'; }
        else if (*p == 'B') { *q++ = 'B'; *q++ = '('; *q++ = 'G'; *q++ = ')'; }
        else                { *q++ = *p; }
        *q = 0;
        while (*s) *d++ = *s++;
        d = put_u(d, n, 2);
        *d++ = '/';
        d = put_u(d, 13u, 2);
        *d = 0;
        lcd_line(0, l);
        show_tone(lbl, k);

        wait_ms(ID_TONE_MS);
        tone_off();
        wait_ms(ID_GAP_MS);
    }
    lcd_line(0, "ID SENT");
    lcd_line(1, "TG 221847989 #");
}


/* ------------------------------------------------------------------- main */
int main(void)
{
    uint8_t key;

    DDRD  = COLS;                           /* columns out, rows in        */
    PORTD = ROWS;                           /* columns LOW, row pull-ups   */
    DDRC  &= (uint8_t)~_BV(BTN_ID);
    PORTC |= _BV(BTN_ID);                   /* SEND ID pull-up             */
    tone_off();
    DDRB  |= (uint8_t)(_BV(LCD_RS) | _BV(LCD_E));   /* LCD2 control pins   */
    DDRC  |= LCD_DMASK;                              /* LCD2 data pins      */
    lcd_init();
    show_idle();
    sei();
    _delay_ms(30);

    for (;;) {
        if (rows_down()) {
            _delay_ms(4);                   /* contact bounce              */
            key = scan_keypad();
            if (key == NO_KEY) continue;

            tone_on(key);                   /* tone first, display after   */
            {
                char lbl[2];
                lbl[0] = LAYOUT[key];
                lbl[1] = 0;
                lcd_line(0, "KEY PRESSED");
                show_tone(lbl, key);
            }
            wait_ms(TONE_MIN_MS);
            while (rows_down()) _delay_ms(2);   /* hold while key is down  */
            tone_off();
            show_idle();
            wait_ms(GAP_MS);
        }
        else if (!(PINC & _BV(BTN_ID))) {
            send_id();
            while (!(PINC & _BV(BTN_ID))) _delay_ms(5);
            wait_ms(GAP_MS);
        }
    }
}