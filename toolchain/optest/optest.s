; Copertura delle istruzioni che i tre programmi di prova e il BASIC non
; esercitano: scorrimenti, NOT, NEG, ADC/SBC, DNZ, push e pop, forme
; assolute di CH. Ogni prova scrive il risultato in RAM e il verificatore
; li confronta con i valori attesi.
;
;   0x0200  risultati, una word per prova

        .alias OUT      512


        .advance 0xC000

reset:  LDA     #OUT
        STA     2                   ; P2 = base dei risultati

; ---- 0: NOT
        LDA     #1234
        NOT
        STA     (2),0

; ---- 2: NEG
        LDA     #1234
        NEG
        STA     (2),2

; ---- 4: NEG su 0x8000, il negato non rappresentabile
        LDA     #0x8000
        NEG
        STA     (2),4

; ---- 6: ASR conserva il segno
        LDA     #0x8000
        ASR
        STA     (2),6

; ---- 8: LSR non lo conserva
        LDA     #0x8000
        LSR
        STA     (2),8

; ---- 10: ASL
        LDA     #0x4001
        ASL
        STA     (2),10

; ---- 12: ROL porta C nel bit 0
        SEC
        LDA     #0x0001
        ROL
        STA     (2),12

; ---- 14: ROR porta C nel bit 15
        SEC
        LDA     #0x0002
        ROR
        STA     (2),14

; ---- 16: ADC con C = 1
        SEC
        LDA     #100
        ADC     #10
        STA     (2),16

; ---- 18: SBC con C = 0 sottrae anche il prestito
        CLC
        LDA     #100
        SBC     #10
        STA     (2),18

; ---- 20: ASLC e LSRC su CH, con il carry uscente
        LDC     #0x81
        ASLC                        ; CH = 0x02, C = 1
        LDA     #0
        ADC     #0                  ; AC = C
        STA     (2),20

; ---- 22: LSRC
        LDC     #0x03
        LSRC                        ; CH = 0x01, C = 1
        LDA     #0
        ADC     #0
        STA     (2),22

; ---- 24: PHA e PLA
        LDA     #0x1234
        PHA
        LDA     #0
        PLA
        STA     (2),24

; ---- 26: PHB e PLB
        LDB     #0x5678
        PHB
        LDB     #0
        PLB
        STB     28
        LDA     28
        STA     (2),26

; ---- 28: DNZC decrementa e restituisce il valore precedente
        LDC     #3
        STC     40
        DNZC    40                  ; CH = 3, M[40] = 2
        TCA
        STA     (2),28

; ---- 30: DNZC su zero non scrive
        LDC     #0
        STC     40
        DNZC    40
        LDC     40
        TCA
        STA     (2),30

; ---- 32: DNZ a 16 bit
        LDA     #1000
        STA     42
        DNZ     42                  ; AC = 1000, M16[42] = 999
        STA     (2),32

; ---- 34: LDC e STC in forma assoluta
        LDC     #0x5A
        STC     >0x0222
        LDC     #0
        LDC     >0x0222
        TCA
        STA     (2),36

; ---- 38: TCB e TBC
        LDC     #0x42
        TCB                         ; BP = 0x0042
        LDB     #0x1234
        TBC                         ; CH = 0x34
        TCA
        STA     (2),38

        LDA     #0xA5
        STA     >0x8004
halt:   BRA     halt

        .advance 0xFFF8
        .dw reset, reset, reset, reset
