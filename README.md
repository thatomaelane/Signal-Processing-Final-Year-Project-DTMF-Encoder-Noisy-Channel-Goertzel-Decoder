# DTMF Encoder, Noisy Channel & Goertzel Decoder

A DTMF signalling link built two ways: a MATLAB virtual laboratory ("DTMF Studio") and a Proteus hardware simulation with two ATmega328P microcontrollers. Keys are encoded as dual tones, sent through a noisy analogue line, filtered and decoded with the Goertzel algorithm.

![MATLAB](https://img.shields.io/badge/MATLAB-R2020a%2B-orange)
![Proteus](https://img.shields.io/badge/Proteus-8-blue)
![C](https://img.shields.io/badge/C-ATmega328P-lightgrey)
![DSP](https://img.shields.io/badge/DSP-Goertzel-purple)
![Status](https://img.shields.io/badge/Status-Completed-brightgreen)

## Project

**Author:** Thato Maelane, BEngTech Electrical Engineering, Tshwane University of Technology, South Africa

**Course:** Signal Processing (SPR307B), final-year project

**Tools:** MATLAB (no Signal Processing Toolbox functions), Proteus 8, embedded C (avr-gcc style)

## Overview

DTMF is the tone signalling used by telephone keypads. Each key sends one low-group tone (697, 770, 852 or 941 Hz) and one high-group tone (1209, 1336, 1477 or 1633 Hz) at the same time. This project builds the whole chain and measures how it behaves in noise:

```
KEYPAD -> ENCODER -> NOISY LINE (AWGN) -> BAND-PASS FILTERS -> GOERTZEL -> DISPLAY
```

The MATLAB model lets you test the algorithms with floating-point maths, while the Proteus design shows the same idea working on an 8-bit microcontroller with no DAC.

## Highlights

- **All 16 DTMF keys and the student number decode correctly** in a clean channel (MATLAB model).
- **Goertzel needs only 8 resonators** (4 low + 4 high) instead of a full FFT, which makes real-time decoding possible on an 8-bit microcontroller: about **8 ms of processing per 25 ms frame**.
- **No DAC on the transmitter:** tones are made by hardware timers and shaped by RC filters, with a worst-case frequency error of **0.156 %** against the ITU-T Q.23 limit of 1.5 %.
- **Noise tolerance measured in MATLAB:** single-key accuracy stayed at 100 % down to −10 dB SNR.
- **Two-microcontroller link in Proteus:** the line between transmitter and receiver is analogue only, so no key value is ever passed digitally.

## System Architecture

```
              Proteus (hardware simulation)
 ┌────────────────────┐                          ┌─────────────────────────┐
 │ U1 ATmega328P      │   LOW tone  (Timer1 SHE) │                         │
 │ DTMF ENCODER       ├───► RC shaper ─┐         │ U5 band-pass  791 Hz    │
 │ keypad + SEND ID   │                ├─► sum ─►│ U6 band-pass 1430 Hz    │
 │ LCD                ├───► RC shaper ─┘  + noise│          │              │
 └────────────────────┘   HIGH tone (Timer2)     │ U2 ATmega328P           │
                                (RV1 sets noise) │ DTMF DECODER (Goertzel) │
                                                 │ LCD + terminal + sounder│
                                                 └─────────────────────────┘
```

| Part | Role |
|---|---|
| U1, ATmega328P | Keypad scan, tone generation, SEND ID button, LCD showing the key and tone pair |
| RC shapers + summing amplifier | Turn timer edges into low and high sine tones and add them into one DTMF signal |
| Noise stage (RV1) | Adds adjustable noise to the DTMF signal to form the noisy line |
| U5 and U6, MFB band-pass filters | Separate the low group (791 Hz, Q 2.5) and the high group (1430 Hz, Q 2.2) |
| U2, ATmega328P | Samples both filter outputs, runs Goertzel, validates and displays the key |

## MATLAB: DTMF Studio

A single self-contained file with a graphical interface (`uifigure`). The DSP library is written from the equations and uses **no toolbox functions** (own FFT, filter, Goertzel and AWGN).

**Signal parameters**

| Parameter | Value |
|---|---|
| Sampling frequency | 8000 Hz |
| Tone duration / gap | 0.2 s / 0.1 s |
| Amplitude per sine | 0.45 (sum peaks at 0.9, no WAV clipping) |
| Keypad | 4 × 4: 1 2 3 A, 4 5 6 B, 7 8 9 C, * 0 # D |

**What it does**
- Encoder: build a key sequence, play the tones, save the transmitted signal as a WAV file.
- Channel: add white Gaussian noise at a chosen SNR.
- Receiver: band-pass filters, Goertzel detection, energy-based segmentation of the keys, decoded text and a table of low and high frequency, amplitudes, margin in dB and status for every key.
- Plots: time signals, spectrum, frame energy, filter response.
- **Noise Lab:** sweeps SNR and plots accuracy, with and without the band-pass filters.
- Extras: load a WAV and decode it, export plots as PNG, export results as CSV, dark and paper themes.
- Text-to-DTMF conversion for the student ID box.

## Proteus: Microcontroller Link

**Tone generation (no DAC)**
- **Low group:** Timer1 toggles the output pin in hardware at pre-calculated switching angles (selective harmonic elimination, four angles per quarter cycle, 18 edges per period) so the 3rd, 5th and 7th harmonics nearly vanish. The compare interrupt only loads the next edge time.
- **High group:** Timer2 in CTC mode makes a plain square wave with no interrupt at all.
- Both are smoothed by a two-stage RC filter. Total harmonic distortion is about 1.6 %.
- Between keys both pins are released (Hi-Z), so the line sits at 2.5 V and the simulation stays fast.

| Key group | Nominal (Hz) | Generated (Hz) |
|---|---|---|
| Low | 697 / 770 / 852 / 941 | 697.1 / 770.1 / 852.2 / 941.2 |
| High | 1209 / 1336 / 1477 / 1633 | 1207.7 / 1336.9 / 1479.3 / 1634.0 |

**Receiver**
- Timer0 triggers the ADC at 19 230.8 Hz and alternates ADC6 (low-group filter) and ADC7 (high-group filter), so each filter output is sampled at **9615.4 Hz**.
- One frame is **N = 240 samples (25 ms)** per group, double-buffered so a frame fills while the previous one is analysed.
- Goertzel with 16-bit state and Q14 coefficients: 4 resonators per group.

**A key is accepted only when, in both groups,**
1. the strongest tone is above an absolute floor,
2. it is at least 6 dB above the runner-up tone,
3. it stands well above the expected noise in one bin,
4. the two groups are within ±13 dB of each other (twist).

A key is confirmed after **2 agreeing frames** (50 ms) and released after 3 bad ones (75 ms), so a short noise dip never repeats the key.

**Displays and outputs**
- LCD: last key, stored count, tone pair and measured SNR; on `#` the whole message.
- Virtual terminal (9600 baud): one line per key with tone pair, SNR, noise and tone level; on `#` a full report with mean, minimum and maximum SNR.
- Sounder: short beep per key and a chime when the student ID matches.
- DTMF has no T or G key, so the initials use the letter keys: **T = A, G = B**.

## Results

### MATLAB accuracy vs SNR (Noise Lab, 6 trials per key)

| SNR (dB) | Goertzel only (%) | Band-pass + Goertzel (%) | Full message (%) |
|---|---|---|---|
| 20 | 100 | 100 | 100 |
| 10 | 100 | 100 | 100 |
| 0 | 100 | 100 | 0 |
| −10 | 100 | 100 | about 0 |
| −20 | 68.75 | 60.31 | about 0 |

Single-key accuracy holds down to −10 dB, while a full 13-key message needs about 10 dB, because every key must be correct. At −20 dB the filtered path did not beat the unfiltered one in this test (see Limitations).

### MATLAB vs microcontroller

| | MATLAB | ATmega328P (Proteus) |
|---|---|---|
| Sampling frequency | 8000 Hz | 9615.4 Hz per group |
| Samples per decision | about 1440 | 240 (25 ms) |
| Arithmetic | floating point | Q14 fixed point |
| Processing gain, 10 log₁₀(N/2) | 28.6 dB | 20.8 dB |

### Proteus
The receiver decodes the student number and initials over the analogue line only. The reported SNR follows the RV1 noise setting directly, and noisy frames are rejected before a wrong key is accepted. A missing key is preferable to a wrong key in a signalling system.

## Repository Structure

```
DTMF-Signal-Processing/
│
├── README.md
│
├── matlab/
│   └── DTMF_Studio.m              (single self-contained file)
│
├── firmware/
│   ├── U1_DTMF_Encoder.c          (transmitter, ATmega328P)
│   └── U2_DTMF_Decoder.c          (receiver, ATmega328P)
│
├── proteus/
│   └── DTMF_Link.pdsprj
│
└── report/
    └── Signal_Processing_Report.pdf
```

## Getting Started

### MATLAB
1. Put the `.m` file in a folder and make it the MATLAB current folder.
2. Type the function name in the Command Window (the file defines a function with the same name as the file; keep the name and the function name identical).
3. Needs MATLAB R2020a or newer. Type a key sequence, tick *Add AWGN noise* if you want noise, then Transmit and Decode.

### Proteus
1. Compile each C file for the ATmega328P at 16 MHz. For example with avr-gcc: `avr-gcc -mmcu=atmega328p -Os -DF_CPU=16000000UL file.c -o file.elf -lm`, then `avr-objcopy -O ihex file.elf file.hex`. [Replace with your own build steps if you used Microchip Studio.]
2. Open the `.pdsprj` in Proteus 8.
3. Load the encoder hex into U1 and the decoder hex into U2, and set both clock frequencies to 16 MHz.
4. Run the simulation, open the virtual terminal on U2 and press keys on the keypad, or press the SEND ID button on U1.
5. Turn RV1 to change the noise and watch the SNR reported on the receiver.

**Sending the student ID:** press SEND ID. It sends `*`, the nine digits, then A and B (for T and G), then `#`. The receiver shows the whole message and a MATCH when it agrees.

## Limitations

- The receiver needs silence between keys: about 75 ms to repeat a key.
- Letters are not part of standard DTMF, so the initials use keys A and B.
- Noise in Proteus is set by hand with a potentiometer, not by a calibrated generator.
- The Noise Lab results use 6 trials per key, so each percentage has a wide margin of error.
- In the MATLAB sweep at −20 dB the band-pass path scored lower than Goertzel alone, so the benefit of the pre-filter is not shown by this data.
- Key-press duration limits (ITU-T Q.24) are not enforced.

## Skills Demonstrated

- Digital signal processing: sampling, spectral leakage, Goertzel algorithm
- Filter design: band-pass biquads and multiple-feedback active filters
- Embedded C on an 8-bit microcontroller (timers, ADC, interrupts, fixed-point maths)
- Analogue shaping, summing and noise injection
- Simulation in MATLAB and Proteus, accuracy testing and uncertainty analysis
- Technical report writing

## Academic Note

This is coursework submitted for the Signal Processing (SPR307B) module at Tshwane University of Technology. It is shared for reference and learning only. Please do not copy it for assessed work.

## Author

**Thato Maelane**

BEngTech Electrical Engineering student, Tshwane University of Technology, South Africa

GitHub: https://github.com/thatomaelane
