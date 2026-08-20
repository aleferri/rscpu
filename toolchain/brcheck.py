#!/usr/bin/env python3
"""Trova i branch relativi fuori portata associando ogni riga del sorgente al
suo indirizzo. Serve perche' la diagnostica dell'assemblatore dice lo
spiazzamento ma non quale salto: con un programma che cresce, un BRA che ieri
era valido oggi non lo e' piu'.

Uso: brcheck.py sorgente.s [grammatica.casm]
"""
import os, re, subprocess, sys, tempfile

BRANCH = {'BRA','BEQ','BNE','BCC','BCS','BPL','BMI','BGE','BLT','BVS','BVC',
          'BCHZ','BCHNZ','BBZ','BBNZ','DJNZ'}


def lax(gram):
    """La grammatica col controllo di portata disattivato: serve un binario
    anche quando un salto e' fuori range, per poter calcolare gli indirizzi."""
    s = open(gram).read()
    s = s.replace('.return .expr REL_FAR( ( t - here - 2 ) & 0xFFFF );', '.return 0;')
    fd, path = tempfile.mkstemp(suffix='.casm')
    os.write(fd, s.encode()); os.close(fd)
    return path


def main(src, gram='rscpu.casm', casm='casm'):
    g = lax(gram)
    out = subprocess.run([casm, '-lang=' + g, '-endian=little', src],
                         capture_output=True, text=True).stdout
    os.unlink(g)
    labs = {m.group(2): int(m.group(3))
            for m in re.finditer(r'@ (\d+) : ([.\w]+)@(\d+)', out)}
    istr = []
    for m in re.finditer(r'@ (\d+) : \d+: (\w+) -> \[([\d ]*)\]', out):
        by = [int(x) for x in m.group(3).split()] if m.group(3).strip() else []
        if by:
            istr.append(int(m.group(1)) - len(by))
    istr.sort()

    codice, glob = [], None
    for i, r in enumerate(open(src).read().split('\n')):
        t = r.split(';')[0].rstrip()
        if not t.strip():
            continue
        m = re.match(r'^([a-z_][a-z_0-9]*):', t)
        if m:
            glob = m.group(1)
        mm = re.match(r'^(?:[.\w]+:)?\s+([A-Z]+)\s*(\S*)', t)
        if mm:
            codice.append((i + 1, mm.group(1), mm.group(2), glob))

    if len(istr) != len(codice):
        print('disallineamento: %d istruzioni, %d righe' % (len(istr), len(codice)))
        return 2
    rotti = 0
    for a, (ln, mn, arg, g) in zip(istr, codice):
        if mn not in BRANCH or not arg or arg.startswith('#'):
            continue
        t = labs.get((g or '') + arg) if arg.startswith('.') else labs.get(arg)
        if t is None:
            continue
        d = t - a - 2
        if d > 127 or d < -128:
            print('  riga %d: %s %s in %s, spiazzamento %d' % (ln, mn, arg, g, d))
            rotti += 1
    print('%d branch fuori portata' % rotti)
    return 1 if rotti else 0


if __name__ == '__main__':
    sys.exit(main(*sys.argv[1:]))
