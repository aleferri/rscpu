#!/usr/bin/env python3
"""Genera rscpu.casm dalle tabelle opcode della spec RSCPU 0.4."""

# (mnemonico, opcode flex, larghezza) - larghezza 16 vieta d = 63
FLEX = [
    ('LDA', 0x40, 16), ('STA', 0x41, 16), ('ADD', 0x42, 16), ('SUB', 0x43, 16),
    ('CMP', 0x44, 16), ('AND', 0x45, 16), ('ORA', 0x46, 16), ('EOR', 0x47, 16),
    ('TST', 0x48, 16),
    ('LDB', 0x49, 16), ('STB', 0x4A, 16), ('ADDB', 0x4B, 16), ('SUBB', 0x4C, 16),
    ('CMPB', 0x4D, 16),
    ('LDC', 0x4E, 8), ('STC', 0x4F, 8), ('ADDC', 0x50, 8), ('SUBC', 0x51, 8),
    ('CMPC', 0x52, 8),
    ('INC', 0x53, 16), ('DEC', 0x54, 16), ('INCC', 0x55, 8), ('DECC', 0x56, 8),
    ('STZ', 0x57, 16), ('STZC', 0x58, 8),
    ('ADC', 0x59, 16), ('SBC', 0x5A, 16),
    ('DNZ', 0x5B, 16), ('DNZC', 0x5C, 8),
]

# mnemonici che hanno anche la forma assoluta a 16 bit
ABS = {'LDA': 0xC0, 'STA': 0xC1, 'LDC': 0xC6, 'STC': 0xC7}

IMM8 = [
    ('LDA', 0x90), ('ADD', 0x91), ('SUB', 0x92), ('CMP', 0x93), ('AND', 0x94),
    ('ORA', 0x95), ('EOR', 0x96), ('TST', 0x97),
    ('ADDB', 0x98), ('SUBB', 0x99), ('CMPB', 0x9A),
    ('LDC', 0x9B), ('ADDC', 0x9C), ('CMPC', 0x9D),
    ('ADC', 0xA0), ('SBC', 0xA1),
    ('ANDC', 0xA2), ('ORC', 0xA3), ('EORC', 0xA4),
]

# (mnemonico, opcode, marcatore): LDA ha anche la forma corta, quindi '##' forza
# quella lunga; LDB non ne ha una corta, quindi '#' basta e non e' ambiguo
IMM16 = [('LDA', 0xC2, '# #'), ('LDB', 0xC5, '#')]

BRANCH = [
    ('BRA', 0x80), ('BEQ', 0x81), ('BNE', 0x82), ('BCS', 0x83), ('BCC', 0x84),
    ('BVS', 0x85), ('BVC', 0x86), ('BMI', 0x87), ('BPL', 0x88), ('BLT', 0x89),
    ('BGE', 0x8A), ('BCHZ', 0x8B), ('BCHNZ', 0x8C), ('BBZ', 0x8D), ('BBNZ', 0x8E),
]

IMPLICIT = [('NOP', 0x00), ('RET', 0x01), ('RTI', 0x02), ('SWI', 0x03),
            ('ROL', 0x0A), ('ROR', 0x0B),
            ('TCB', 0x10), ('TBC', 0x11),
            ('ASL', 0x14), ('LSR', 0x15), ('ASR', 0x16),
            ('ASLC', 0x17), ('LSRC', 0x18),
            ('PHA', 0x19), ('PLA', 0x1A), ('PHB', 0x1B), ('PLB', 0x1C),
            ('NOT', 0x1D), ('NEG', 0x1E), ('WAIT', 0x1F)]

# forme con operando implicito EA = BP: un byte, nessun byte flex, nessuna
# passata di ALU per l'indirizzo perche' BP pilota gia' il bus indirizzi
IMPLIED_BP = [('LDA', 0x0C), ('STA', 0x0D), ('LDC', 0x0E), ('STC', 0x0F),
              ('STZ', 0x12), ('STZC', 0x13)]

# forme registro: (mnemonico, registro sorgente, opcode)
# mnemonico -> [(registro sorgente, opcode)]; le forme con lo stesso pattern
# e lo stesso tipo devono stare in UN solo .opcode, il match non le distingue
REGFORM = {
    'JMP': [('BP', 0x04)],
    'JSR': [('BP', 0x05)],
    'LDB': [('AC', 0x06)],
    'LDA': [('BP', 0x07), ('CH', 0x08)],
    'LDC': [('AC', 0x09)],
}

out = []
w = out.append

w('// RSCPU - definizione per casmeleon')
w('// Generato da gen_casm.py, tabelle di rscpu-isa.md revisione 0.4')
w('// La lunghezza dell\'istruzione e\' nei due bit alti dell\'opcode.')
w('')
w('.num 16 "0x" ""')
w('.num 2 "0b" ""')
w('')
w('.set Regs {')
w('    AC;')
w('    BP;')
w('    CH;')
w('}')
w('')

w('// ---- byte flex: modo nei bit 7:6, D o offset nei bit 5:0')
w('')
w('.inline F_DIR')
w('.with ( d : Ints ) -> {')
w('    .if d < 0 || d > 63 {')
w('        .error d, "la forma diretta copre solo la scratchpad 0..63";')
w('    }')
w('    .return d;')
w('}')
w('')
w('.inline F_DIR16')
w('.with ( d : Ints ) -> {')
w('    .if d == 63 {')
w('        .error d, "accesso a 16 bit con D = 63 riservato, usa la forma assoluta";')
w('    }')
w('    .return .expr F_DIR( d );')
w('}')
w('')
w('.inline F_BPD')
w('.with ( d : Ints ) -> {')
w('    .return 0x40 + .expr F_DIR( d );')
w('}')
w('')
w('.inline F_PTR')
w('.with ( p : Ints, n : Ints ) -> {')
w('    .if n < 0 || n > 63 {')
w('        .error n, "offset del modo puntatore fuori da 0..63";')
w('    }')
w('    .if p == 0 {')
w('        .return 0x80 + n;')
w('    } .else {')
w('        .if p == 2 {')
w('            .return 0xC0 + n;')
w('        } .else {')
w('            .error p, "solo (0) e (2) sono slot puntatore";')
w('        }')
w('    }')
w('    .return 0;')
w('}')
w('')
w('.inline CK_IMM8')
w('.with ( k : Ints ) -> {')
w('    .if k < 0 || k > 255 {')
w('        .error k, "immediato a 8 bit fuori da 0..255";')
w('    }')
w('    .return k;')
w('}')
w('')
w('.inline CK_ADDR')
w('.with ( a : Ints ) -> {')
w('    .if a < 0 || a > 65535 {')
w('        .error a, "indirizzo fuori dai 64 KB";')
w('    }')
w('    .return a;')
w('}')
w('')
# .error accetta un identificatore e non un'espressione: questo inline serve
# solo a far arrivare lo spiazzamento dentro il messaggio d'errore
w('.inline REL_FAR')
w('.with ( delta : Ints ) -> {')
w('    .error delta, "salto relativo fuori portata, spiazzamento a 16 bit";')
w('    .return 0;')
w('}')
w('')
w('.inline REL8')
w('.with ( t : Ints, here : Ints ) -> {')
w('    // il meno unario non e\' supportato: il controllo di portata sta')
w('    // sulla differenza a 16 bit non segnata, valida se <= 127 o >= 0xFF80')
w('    // t == 0 significa simbolo non ancora risolto nella prima passata:')
w('    // controllare la portata li\' abortirebbe la compilazione di ogni')
w('    // salto in avanti, quindi il controllo vale solo sui simboli noti')
w('    .if t != 0 {')
w('        .if ( ( t - here - 2 ) & 0xFFFF ) > 127 {')
w('            .if ( ( t - here - 2 ) & 0xFFFF ) < 0xFF80 {')
w('                .return .expr REL_FAR( ( t - here - 2 ) & 0xFFFF );')
w('            }')
w('        }')
w('    }')
w('    .return ( t - here - 2 ) & 0xFF;')
w('}')
w('')

w('// ---- forme flex: d diretto, (d),BP indicizzato, (p),n puntatore')
w('')
for mn, op, width in FLEX:
    chk = 'F_DIR16' if width == 16 else 'F_DIR'
    w('.opcode %s {{ d }}' % mn)
    w('.with ( d : Ints ) -> {')
    if mn in ABS:
        w('    .if d > 63 {')
        w('        .out [ 0x%02X, .expr CK_ADDR( d ) & 0xFF, d >> 8 ];' % ABS[mn])
        w('    } .else {')
        w('        .out [ 0x%02X, .expr %s( d ) ];' % (op, chk))
        w('    }')
    else:
        w('    .out [ 0x%02X, .expr %s( d ) ];' % (op, chk))
    w('}')
    w('')
    w('.opcode %s {{ ( d ) , r }}' % mn)
    w('.with ( d : Ints, r : Regs ) -> {')
    w('    .if r != BP {')
    w('        .error d, "il modo indicizzato usa solo BP";')
    w('    }')
    w('    .out [ 0x%02X, .expr F_BPD( d ) ];' % op)
    w('}')
    w('')
    w('.opcode %s {{ ( p ) , n }}' % mn)
    w('.with ( p : Ints, n : Ints ) -> {')
    w('    .out [ 0x%02X, .expr F_PTR( p, n ) ];' % op)
    w('}')
    w('')

w('// ---- forma assoluta forzata con >')
w('')
for mn, op in ABS.items():
    w('.opcode %s {{ > a }}' % mn)
    w('.with ( a : Ints ) -> {')
    w('    .out [ 0x%02X, .expr CK_ADDR( a ) & 0xFF, a >> 8 ];' % op)
    w('}')
    w('')

w('// ---- immediati a 8 bit')
w('')
for mn, op in IMM8:
    w('.opcode %s {{ # k }}' % mn)
    w('.with ( k : Ints ) -> {')
    if mn == 'LDA':
        w('    .if k > 255 {')
        w('        .out [ 0xC2, k & 0xFF, k >> 8 ];')
        w('    } .else {')
        w('        .out [ 0x%02X, .expr CK_IMM8( k ) ];' % op)
        w('    }')
    else:
        w('    .out [ 0x%02X, .expr CK_IMM8( k ) ];' % op)
    w('}')
    w('')

w('// SUBC #k non ha opcode: e\' ADDC del complemento modulo 256')
w('.opcode SUBC {{ # k }}')
w('.with ( k : Ints ) -> {')
w('    .out [ 0x9C, ( 0x100 - .expr CK_IMM8( k ) ) & 0xFF ];')
w('}')
w('')

w('// ---- immediati a 16 bit')
w('')
for mn, op, mark in IMM16:
    w('.opcode %s {{ %s k }}' % (mn, mark))
    w('.with ( k : Ints ) -> {')
    w('    .out [ 0x%02X, .expr CK_ADDR( k ) & 0xFF, k >> 8 ];' % op)
    w('}')
    w('')

w('// ---- forme con operando implicito (BP)')
w('')
for mn, op in IMPLIED_BP:
    w('.opcode %s {{ ( r ) }}' % mn)
    w('.with ( r : Regs ) -> {')
    w('    .if r != BP {')
    w('        .error r, "l\'operando implicito e\' solo (BP)";')
    w('    }')
    w('    .out [ 0x%02X ];' % op)
    w('}')
    w('')

w('// ---- forme registro')
w('')
for mn, forms in REGFORM.items():
    w('.opcode %s {{ r }}' % mn)
    w('.with ( r : Regs ) -> {')
    depth = 0
    for reg, op in forms:
        pad = '    ' * (depth + 1)
        w('%s.if r == %s {' % (pad, reg))
        w('%s    .out [ 0x%02X ];' % (pad, op))
        w('%s} .else {' % pad)
        depth += 1
    pad = '    ' * (depth + 1)
    w('%s.error r, "registro non valido per questa forma";' % pad)
    for d in range(depth, 0, -1):
        w('%s}' % ('    ' * d))
    w('}')
    w('')

w('// ---- salti assoluti')
w('')
for mn, op in [('JMP', 0xC3), ('JSR', 0xC4)]:
    w('.opcode %s {{ a }}' % mn)
    w('.with ( a : Ints ) -> {')
    w('    .out [ 0x%02X, .expr CK_ADDR( a ) & 0xFF, a >> 8 ];' % op)
    w('}')
    w('')

w('// ---- branch relativi e DJNZ')
w('')
for mn, op in BRANCH + [('DJNZ', 0x9E)]:
    w('.opcode %s {{ t }}' % mn)
    w('.with ( t : Ints ) -> {')
    w('    .out [ 0x%02X, .expr REL8( t, .addr ) ];' % op)
    w('}')
    w('')

w('// ---- flag')
w('')
w('.opcode FLG {{ # k }}')
w('.with ( k : Ints ) -> {')
w('    .out [ 0x9F, .expr CK_IMM8( k ) ];')
w('}')
w('')
for al, mask in [('CLC', 0x01), ('CLV', 0x02), ('CLZ', 0x04), ('CLI', 0x08),
                 ('SEC', 0x10), ('SEI', 0x80)]:
    w('.opcode %s {{ }}' % al)
    w('.with ( ) -> {')
    w('    .out [ 0x9F, 0x%02X ];' % mask)
    w('}')
    w('')

w('// ---- implicite')
w('')
for mn, op in IMPLICIT:
    w('.opcode %s {{ }}' % mn)
    w('.with ( ) -> {')
    w('    .out [ 0x%02X ];' % op)
    w('}')
    w('')

w('// ---- alias')
w('')
# alias dei trasferimenti fra registri: nomi tradizionali per le forme
# canoniche LDB AC, LDA BP, LDC AC, LDA CH
for al, op in [('TAB', 0x06), ('TBA', 0x07), ('TCA', 0x08), ('TAC', 0x09)]:
    w('.opcode %s {{ }}' % al)
    w('.with ( ) -> {')
    w('    .out [ 0x%02X ];' % op)
    w('}')
    w('')

for al, target in [('INB', ('ADDB', 0x98, 1)), ('DEB', ('SUBB', 0x99, 1))]:
    mn, op, k = target
    w('.opcode %s {{ }}' % al)
    w('.with ( ) -> {')
    w('    .out [ 0x%02X, %d ];' % (op, k))
    w('}')
    w('')

open('rscpu.casm', 'w').write('\n'.join(out) + '\n')
print('rscpu.casm:', len(out), 'righe')
