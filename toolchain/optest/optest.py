#!/usr/bin/env python3
"""Copertura delle istruzioni non esercitate dai programmi di prova."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import sim

ATTESI = [
 (0,  (~1234) & 0xFFFF,      'NOT 1234'),
 (2,  (-1234) & 0xFFFF,      'NEG 1234'),
 (4,  0x8000,                'NEG 0x8000, non rappresentabile'),
 (6,  0xC000,                'ASR conserva il segno'),
 (8,  0x4000,                'LSR non conserva il segno'),
 (10, 0x8002,                'ASL'),
 (12, 0x0003,                'ROL porta C nel bit 0'),
 (14, 0x8001,                'ROR porta C nel bit 15'),
 (16, 111,                   'ADC con C=1'),
 (18, 89,                    'SBC con C=0 sottrae il prestito'),
 (20, 1,                     'ASLC: bit 7 nel carry'),
 (22, 1,                     'LSRC: bit 0 nel carry'),
 (24, 0x1234,                'PHA e PLA'),
 (26, 0x5678,                'PHB e PLB'),
 (28, 3,                     'DNZC restituisce il valore precedente'),
 (30, 0,                     'DNZC su zero non decrementa'),
 (32, 1000,                  'DNZ a 16 bit'),
 (36, 0x5A,                  'LDC e STC in forma assoluta'),
 (38, 0x34,                  'TCB e TBC'),
]

def main(img='optest.bin'):
    c = sim.RSCPU(open(img, 'rb').read())
    c.run(5000)
    ok = 0
    for off, att, nome in ATTESI:
        got = c.rd16(0x0200 + off)
        if got == att:
            ok += 1
        else:
            print('  FALLITO %-42s atteso %04X, ottenuto %04X' % (nome, att, got))
    print('%d/%d istruzioni verificate' % (ok, len(ATTESI)))
    return 0 if ok == len(ATTESI) else 1

if __name__ == '__main__':
    sys.exit(main(*sys.argv[1:]))
