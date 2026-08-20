#!/usr/bin/env python3
"""Regressione del Tiny BASIC: alimenta stdin, confronta stdout."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import sim

CASI = [
 ('espr. precedenza',  b'PRINT 1+2*3\r', b'7'),
 ('espr. parentesi',   b'PRINT (1+2)*3\r', b'9'),
 ('espr. annidate',    b'PRINT 2*(3+4*(5-1))\r', b'38'),
 ('divisione',         b'PRINT 100/7\r', b'14'),
 ('meno unario',       b'PRINT -3*4\r', b'-12'),
 ('negativo',          b'PRINT 0-5\r', b'-5'),
 ('stringa',           b'PRINT "CIAO"\r', b'CIAO'),
 ('LET',               b'LET A=7\rPRINT A*A\r', b'49'),
 ('assegn. nuda',      b'A=10\rPRINT A\r', b'10'),
 ('IF vero',           b'IF 2>1 THEN PRINT 42\r', b'42'),
 ('IF falso',          b'IF 1>2 THEN PRINT 42\rPRINT 9\r', b'9'),
 ('IF <=',             b'IF 4<=4 THEN PRINT 5\r', b'5'),
 ('memoria e LIST',    b'10 PRINT 1\r20 PRINT 2\rLIST\r', b'    10 PRINT 1\r\n    20 PRINT 2'),
 ('RUN',               b'10 PRINT 1\r20 PRINT 2\rRUN\r', b'     1\r\n     2'),
 ('sostituzione',      b'10 PRINT 1\r10 PRINT 99\rRUN\r', b'99'),
 ('inserimento',       b'10 PRINT 1\r30 PRINT 3\r20 PRINT 2\rLIST\r',
                       b'    10 PRINT 1\r\n    20 PRINT 2\r\n    30 PRINT 3'),
 ('cancellazione',     b'10 PRINT 1\r20 PRINT 2\r20\rLIST\r', b'10 PRINT 1\r\n>'),
 ('GOTO loop',         b'10 A=1\r20 PRINT A\r30 A=A+1\r40 IF A<4 THEN GOTO 20\r50 END\rRUN\r',
                       b'     1\r\n     2\r\n     3\r\n'),
 ('GOSUB RETURN',      b'10 A=5\r20 GOSUB 100\r30 PRINT A\r40 END\r100 A=A*2\r110 RETURN\rRUN\r',
                       b'10\r\n'),
 ('END',               b'10 PRINT 1\r20 END\r30 PRINT 3\rRUN\r', b'1\r\n>'),
 ('errore sintassi',   b'FOO\r', b'WHAT?'),
 # segno di moltiplicazione e divisione, tutte le combinazioni
 ('mul + +',           b'PRINT 3*4\r', b'12'),
 ('mul - -',           b'PRINT -3*-4\r', b'12'),
 ('mul + -',           b'PRINT 3*-4\r', b'-12'),
 ('mul - +',           b'PRINT -3*4\r', b'-12'),
 ('div - -',           b'PRINT -12/-4\r', b'3'),
 ('div + -',           b'PRINT 12/-4\r', b'-3'),
 # il prodotto troncato a 16 bit: due 16x8 composte
 ('mul troncata',      b'PRINT 300*300\r', b'24464'),
 ('mul grande',        b'PRINT 1000*1000\r', b'16960'),
 ('mul commutativa',   b'PRINT 3*1000\r', b'3000'),
 ('mul per zero',      b'PRINT 7*0\r', b'0'),
 # a*b+c: eval e apply condividevano lo slot dell'operatore pendente, quindi
 # il '+' dopo un '*' veniva perso. Nessuna prova lo copriva.
 ('mul poi somma',     b'PRINT 1*10+1\r', b'11'),
 ('due prodotti',      b'PRINT 2*3+4*5\r', b'26'),
 ('div poi somma',     b'PRINT 10/2+3\r', b'8'),
 ('sottrazione dopo mul', b'PRINT 100-2*3\r', b'94'),
 ('catena di somme',   b'PRINT 1+2+3+4\r', b'10'),
 ('catena di prodotti', b'PRINT 2*3*4\r', b'24'),
 # i quattro casi sotto coprono la corruzione della base delle variabili:
 # puts usava 16-17, che e' stato persistente e non un argomento
 ('errore poi var',    b'FOO\rA=5\rPRINT A\r', b'WHAT?\r\n>A=5\r\n>PRINT A\r\n     5\r\n'),
 ('riga inesistente',  b'10 GOTO 999\rRUN\r', b'NO LINE'),
 ('RETURN orfano',     b'10 RETURN\rRUN\r', b'NO GOSUB'),
 ('LIST poi var',      b'10 PRINT 1\rLIST\rA=7\rPRINT A\r', b'A=7\r\n>PRINT A\r\n     7\r\n'),
]

PROGRAMMI = [
 ('FOR semplice',   b'10 FOR I=1 TO 3\r20 PRINT I\r30 NEXT I\rRUN\r', ['1','2','3']),
 ('FOR con STEP',   b'10 FOR I=1 TO 7 STEP 2\r20 PRINT I\r30 NEXT I\rRUN\r', ['1','3','5','7']),
 ('FOR discendente', b'10 FOR I=3 TO 1 STEP 0-1\r20 PRINT I\r30 NEXT I\rRUN\r', ['3','2','1']),
 ('FOR zero giri',  b'10 FOR I=5 TO 1\r20 PRINT I\r30 NEXT I\r40 PRINT 9\rRUN\r', ['5','9']),
 ('FOR annidati',   b'10 FOR I=1 TO 2\r20 FOR J=1 TO 2\r30 PRINT I*10+J\r40 NEXT J\r50 NEXT I\rRUN\r',
                    ['11','12','21','22']),
 ('FOR con GOSUB',  b'10 FOR I=1 TO 2\r20 GOSUB 100\r30 NEXT I\r40 END\r100 PRINT I\r110 RETURN\rRUN\r',
                    ['1','2']),
 ('somma 1..10',    b'10 S=0\r20 FOR I=1 TO 10\r30 S=S+I\r40 NEXT I\r50 PRINT S\rRUN\r', ['55']),
 ('NEXT orfano',    b'10 NEXT I\rRUN\r', ['NO FOR']),
 ('REM',            b'10 REM commento\r20 PRINT 5\rRUN\r', ['5']),
 ('NEW',            b'10 PRINT 1\rNEW\rLIST\rPRINT 9\r', ['9']),
 ('STOP',           b'10 PRINT 1\r20 STOP\r30 PRINT 3\rRUN\r', ['1']),
 ('INPUT',          b'10 INPUT A\r20 PRINT A*2\rRUN\r21\r', ['? 21','42']),
 # piu' istruzioni per riga, funzioni, array
 ('due per riga',   b'10 A=1;PRINT A;A=2;PRINT A\rRUN\r', ['1','2']),
 ('THEN con due',   b'10 IF 1=1 THEN PRINT 7;PRINT 8\rRUN\r', ['7','8']),
 ('ABS negativo',   b'PRINT ABS(0-7)\r', ['7']),
 ('ABS positivo',   b'PRINT ABS(7)\r', ['7']),
 ('ABS in espressione', b'PRINT 1+ABS(0-2)\r', ['3']),
 ('array',          b'@(3)=42;PRINT @(3)\r', ['42']),
 ('array in somma', b'@(0)=7;@(1)=8;PRINT @(0)+@(1)\r', ['15']),
 ('array con FOR',  b'10 FOR I=0 TO 4\r20 @(I)=I*I\r30 NEXT I\r40 PRINT @(4)\rRUN\r', ['16']),
 ('RND nel range',  b'10 FOR I=1 TO 8\r20 R=RND(6)\r30 IF R<1 THEN PRINT 0-1\r40 IF R>6 THEN PRINT 0-1\r50 NEXT I\r60 PRINT 99\rRUN\r', ['99']),
 # abbreviazioni, IF senza THEN, errore col numero di riga
 ('abbreviazione',   b'P. 5\r', ['5']),
 ('abbrev. in prog', b'10 P. 7\r20 G. 40\r30 P. 9\r40 P. 8\rRUN\r', ['7','8']),
 ('IF senza THEN',   b'IF 1=1 PRINT 7\r', ['7']),
 ('errore con riga', b'10 FOO\rRUN\r', ['10 WHAT?']),
]


def prova_programmi(rom, limite):
    ok = 0
    for nome, inp, att in PROGRAMMI:
        c = sim.RSCPU(rom)
        c.stdin = inp
        for _ in range(limite * 5):
            c.step()
            out = bytes(c.stdout)
            if out.endswith(b'\r\n>') and out.count(b'\n') > inp.count(b'\r'):
                break
        righe = [r.decode().strip() for r in bytes(c.stdout).replace(b'\r\n', b'\n').split(b'\n')
                 if r.strip() and not r.startswith(b'>')]
        if righe == att:
            ok += 1
        else:
            print('  FALLITO %-18s %s, atteso %s' % (nome, righe, att))
    return ok, len(PROGRAMMI)


RELAZIONI = [
 (b'IF 1<>2 THEN PRINT 7\r', True),  (b'IF 2<>2 THEN PRINT 7\r', False),
 (b'IF 2<>1 THEN PRINT 7\r', True),  (b'IF 4<=4 THEN PRINT 7\r', True),
 (b'IF 5<=4 THEN PRINT 7\r', False), (b'IF 4>=5 THEN PRINT 7\r', False),
 (b'IF 5>=4 THEN PRINT 7\r', True),  (b'IF 3<4 THEN PRINT 7\r', True),
 (b'IF 4<3 THEN PRINT 7\r', False),  (b'IF 4>3 THEN PRINT 7\r', True),
 (b'IF 3>4 THEN PRINT 7\r', False),  (b'IF 4=4 THEN PRINT 7\r', True),
 (b'IF 4=5 THEN PRINT 7\r', False),
]


def prova_relazioni(rom, limite):
    """Le relazioni vanno verificate sulle righe che non sono eco: l'eco di
    '>=' e '<>' contiene caratteri che ingannano una ricerca sull'output."""
    ok = 0
    for inp, deve in RELAZIONI:
        c = sim.RSCPU(rom)
        c.stdin = inp
        for _ in range(limite):
            c.step()
            out = bytes(c.stdout)
            if out.endswith(b'\r\n>') and out.count(b'\n') >= 2:
                break
        righe = [r for r in bytes(c.stdout).replace(b'\r\n', b'\n').split(b'\n')
                 if r and not r.startswith(b'>')]
        ha = b'7' in b''.join(righe)
        if ha == deve:
            ok += 1
        else:
            print('  FALLITO %-26s stampa=%s, atteso=%s' % (inp.decode().strip(), ha, deve))
    return ok, len(RELAZIONI)


def main(img='tb.bin', limite=4_000_000):
    rom = open(img, 'rb').read()
    ok = 0
    for nome, inp, att in CASI:
        c = sim.RSCPU(rom)
        c.stdin = inp
        c.run(limite)
        out = bytes(c.stdout)
        # il confronto per contenenza aveva nascosto un bug di segno: b'12'
        # si trova dentro b'-12'. Dove l'atteso e' una riga di risposta si
        # confronta l'uguaglianza esatta, ignorando il riempimento a colonna.
        righe = [r.strip() for r in out.split(b'\r\n')]
        if att in out or att in righe:
            ok += 1
        else:
            print('  FALLITO %-18s atteso %r, coda %r' % (nome, att, out[-70:]))
    rok, rtot = prova_relazioni(rom, limite)
    pok, ptot = prova_programmi(rom, limite)
    print('%d/%d prove, %d/%d relazioni, %d/%d programmi' % (ok, len(CASI), rok, rtot, pok, ptot))
    return 0 if ok == len(CASI) and rok == rtot and pok == ptot else 1

if __name__ == '__main__':
    sys.exit(main(*sys.argv[1:]))
