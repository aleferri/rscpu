; Terzo sondaggio: le primitive che basic.s e basic2.s non coprono.
;
; - mul16 troncato a 16 bit, che e' quello che serve al BASIC: 31 byte contro i
;   44 della versione a 32 bit di basic.s, perche' il prodotto alto non serve
; - div16 in loco, quoziente sul dividendo
; - print_dec, conversione a decimale ASCII: e' il pezzo che combina div16 con
;   l'output a byte, e nessuno degli altri due lo esercitava
; - dispatch attraverso una tabella in ROM scritta con .dw di etichette
;
; 40-41 A / quoziente     42-43 B / divisore    44-45 prodotto / resto
; 46    contatore         48-49 appoggio        50-51 puntatore cifre

        .advance 0xC000

reset:
; ---- 1234 * 56 = 69104
        LDA     #1234
        STA     40
        LDA     #56
        STA     42
        JSR     mul16
        LDA     44
        STA     >0x0100

; ---- 30000 / 7 = 4285 resto 5
        LDA     #30000
        STA     40
        LDA     #7
        STA     42
        JSR     div16
        LDA     40
        STA     >0x0102         ; quoziente
        LDA     44
        STA     >0x0104         ; resto

; ---- -1234 * 3 = -3702, il troncamento a 16 bit deve dare il complemento giusto
        LDA     #1234
        STA     40
        LDA     #0
        SUB     40
        STA     40              ; A = -1234
        LDA     #3
        STA     42
        JSR     mul16
        LDA     44
        STA     >0x0106

; ---- print di 12345 in decimale, cifre ASCII a 0x0110
        LDA     #12345
        STA     40
        JSR     print_dec

; ---- dispatch indiretto attraverso una tabella, token 2 -> handler_c
        LDA     #disp_tbl
        STA     56              ; base della tabella
        LDA     #2              ; token
        ASL                     ; indice in word
        STA     58
        LDB     58
        LDA     (56),BP         ; AC = indirizzo dell'handler
        LDB     AC
        JMP     BP

fine:   LDA     #0xA5
        STA     >0x8000
halt:   BRA     halt

; ============================================================
; mul16: 40 * 42 -> 44, troncato a 16 bit (semantica BASIC)
; shift-and-add, il bit del moltiplicatore esce da LSR nel carry
; ============================================================
mul16:  LDA     #0
        STA     44
        LDC     #16
        STC     46
.loop:  LDA     42
        LSR                     ; bit 0 di B in C
        STA     42
        BCC     .no
        LDA     44
        ADD     40
        STA     44
.no:    LDA     40
        ASL                     ; A <<= 1
        STA     40
        DECC    46
        BNE     .loop
        RET

; ============================================================
; div16: 40 / 42 -> quoziente in 40, resto in 44   (unsigned)
; divisione con restituzione, resto a 17 bit gestito con BCS
; ============================================================
div16:  LDA     #0
        STA     44
        LDC     #16
        STC     46
.loop:  LDA     40
        ASL                     ; dividendo <<= 1, bit alto in C
        STA     40
        LDA     44
        ROL                     ; resto = resto<<1 | C
        STA     44
        BCS     .sub            ; resto oltre i 16 bit: sicuramente >= divisore
        CMP     42
        BCC     .skip
.sub:   SUB     42
        STA     44
        INC     40              ; bit 0 del quoziente, era zero dopo ASL
.skip:  DECC    46
        BNE     .loop
        RET

; ============================================================
; print_dec: 40 -> cifre ASCII a 0x0110, terminate da zero
; divide per 10 raccogliendo i resti, poi le inverte
; ============================================================
print_dec:
        LDA     #0x0120
        STA     50              ; scrive a ritroso da 0x0120
        LDC     #0
        STC     48              ; conteggio cifre
.next:  LDA     #10
        STA     42
        JSR     div16           ; 40 /= 10, resto in 44
        LDC     44
        ADDC    #48             ; ASCII
        LDA     50
        SUB     #1
        STA     50
        LDB     50
        STC     (BP)            ; deposita la cifra
        INCC    48
        LDA     40
        BNE     .next           ; quoziente non nullo: continua
; ricopia in avanti a 0x0110
        LDB     50
        LDA     #0x0110
        STA     52
.copy:  LDC     (BP)
        ADDB    #1
        STB     54
        LDB     52
        STC     (BP)
        ADDB    #1
        STB     52
        LDB     54
        DECC    48
        BNE     .copy
        LDB     52
        STZC    (BP)            ; terminatore
        RET

; ============================================================
; tre handler e la tabella, per il dispatch
; ============================================================
handler_a:
        LDA     #0xAA
        STA     >0x0108
        JMP     fine
handler_b:
        LDA     #0xBB
        STA     >0x0108
        JMP     fine
handler_c:
        LDA     #0xCC
        STA     >0x0108
        JMP     fine

disp_tbl:
        .dw     handler_a, handler_b, handler_c

        .advance 0xFFF8
        .dw reset, reset, reset, reset
