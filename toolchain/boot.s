; RSCPU - boot, inizializzazione dati, tre test
;
; Allocazione della scratchpad secondo l'ABI, §12 della spec.
;   0-1    P0, 2-3 P2      volatili, li imposta il chiamato
;   4-11   area argomenti e valori di ritorno, del chiamante
;   12-13  reset            costante di confronto 1899
;   30-31  reset            gt osservabile      32-33 count osservabile
;   14     find_treasure    pz        15 t      16-17 v e i
;   18-19  sieve            flags     20-21 SIZE+1   22-23 i
;   24-25  sieve            prime     26-27 count    28 iter
;
; find_treasure e sieve non si chiamano fra loro, quindi per la regola di
; overlay potrebbero condividere gli stessi slot; restano disgiunte perche'
; c'e' spazio e si legge meglio.
;
; Esito su 0x8000: 0xA5 tutto passato, 0xE1..0xE3 test fallito

        .advance 0xC000

reset:
        LDA     #1899           ; comparando del test 3, locale di reset
        STA     12

; ---- test 1: bin2dec(219) deve dare 2, 1, 9 nell'area di ritorno
        LDC     #219
        JSR     bin2dec
        LDC     4
        CMPC    #2
        BNE     fail1
        LDC     5
        CMPC    #1
        BNE     fail1
        LDC     6
        CMPC    #9
        BNE     fail1

; ---- test 2: find_treasure(path, 1) deve dare 3
        LDA     #path           ; puntatore nel primo registro argomento
        LDC     #1              ; start nel registro byte
        JSR     find_treasure
        STA     30              ; osservabile
        CMP     #3
        BNE     fail2

; ---- test 3: crivello, flags e SIZE+1 nei due registri a 16 bit
        LDA     #0x0100
        LDB     #8191
        JSR     sieve
        STA     32              ; osservabile
        CMP     12
        BNE     fail3

        LDA     #0xA5
        STA     >0x8000
halt:   BRA     halt

fail1:  LDA     #0xE1
        STA     >0x8000
        BRA     halt
fail2:  LDA     #0xE2
        STA     >0x8000
        BRA     halt
fail3:  LDA     #0xE3
        STA     >0x8000
        BRA     halt

softint:
        RTI

; ============================================================
; bin2dec: CH = valore 0..255 -> byte 4, 5, 6 nell'area di ritorno
; Il resto sta in AC e la cifra in CH: il prestito di SUB e' la
; condizione del loop, e ADDC non tocca le flag.
; ============================================================
bin2dec:
        LDA     CH
        LDC     #0xFF
.h100:  ADDC    #1
        SUB     #100
        BCS     .h100
        ADD     #100
        STC     4
        LDC     #0xFF
.d10:   ADDC    #1
        SUB     #10
        BCS     .d10
        ADD     #10
        STC     5
        LDC     AC
        STC     6
        RET

; ============================================================
; find_treasure: AC = path, CH = start -> AC = gt
; ============================================================
find_treasure:                  ; AC = path, CH = start -> AC = gt
        STA     0               ; base per il modo 01
        LDA     #0              ; gt = 0
        STA     16              ; azzera la word di indice
        STC     16              ; byte basso = start
        LDC     (0),0           ; path[0]
        STC     14              ; pz
        LDC     #30
        STC     15              ; t = 30
        LDB     16              ; i = start
.loop:  LDC     (0),BP          ; v = path[i]
        TCB                     ; i = v, subito: BP non serve piu' per l'accesso
        CMPC    14              ; v - pz
        BEQ     .no             ; v == pz: niente incremento
        ADC     #0              ; v != pz, quindi C = 1 vale v > pz
.no:    CMPC    #255            ; CH e' ancora v
        BEQ     .done
        DECC    15              ; t--
        BNE     .loop
        LDA     #255
.done:  RET

; ============================================================
; sieve: AC = base flags, BP = SIZE+1 -> AC = count
; ============================================================
sieve:                          ; AC = base flags, BP = SIZE+1 -> AC = count
        STA     18              ; flags
        STB     20              ; SIZE+1
        ADD     20
        STA     34              ; limite assoluto = flags + SIZE+1
        LDC     #10
        STC     28              ; iter
.iter:  LDA     #0
        STA     26              ; count = 0
        STA     22              ; i = 0
        LDB     18              ; BP = puntatore assoluto a flags[0]
        LDC     #1
.init:  STC     (BP)            ; flags[p] = 1
        ADDB    #1
        CMPB    34
        BCC     .init
        LDA     #0
        LDB     AC              ; BP = 0: il loop di init l'ha lasciato al limite
; i vive in BP per tutto il loop esterno, salvato solo dove BP serve per k
.outer: LDC     (18),BP
        BCHZ    .nexti
        STB     22              ; i serve dopo, BP sta per essere riusato
        TBA                     ; AC = i, senza rileggerlo dalla memoria
        ASL                     ; 2i
        ADD     #3
        STA     24              ; prime = 2i+3
        ADDB    24              ; BP = i + prime = k, BP conteneva ancora i
        ADDB    18              ; BP = flags + k, puntatore assoluto
        CMPB    34
        BCS     .nocross
.inner: STZC    (BP)            ; flags[k] = 0
        ADDB    24
        CMPB    34
        BCC     .inner
.nocross:
        INC     26
        LDB     22
.nexti: ADDB    #1
        CMPB    20
        BCC     .outer
        DECC    28
        BNE     .iter
        LDA     26
        RET

; ============================================================
; path per find_treasure, in ROM
; catena: 1 -> 9 -> 2 -> 40 -> 255, pz = path[0] = 5
; i valori maggiori di 5 sono 9, 40 e 255, quindi gt = 3
; ============================================================
path:   .db 5, 9, 40, 0, 0, 0, 0, 0, 0, 2
        .db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        .db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        .db 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        .db 255

; ---- vettori
        .advance 0xFFF8
        .dw reset, softint, reset, reset
