#!/usr/bin/env python3
"""Simulatore RSCPU, scritto da rscpu-isa.md e non dalla grammatica casmeleon.

Modella: scratchpad 0..63 con write-through e snoop, stack a 8 slot indirizzato
da SP, flag C V N Z I, aritmetica su BP e CH senza flag, branch che leggono i
registri direttamente.
"""
import sys

ROM_BASE = 0xC000

# ---- modello di temporizzazione di §8.1
# un ciclo macchina fa una cosa sola: un accesso esterno, una passata di ALU,
# oppure un caricamento di MAR da una sorgente gia' pronta

FLEX_W16 = set(range(0x40, 0x4E)) - {0x4E, 0x4F} | {0x53, 0x54, 0x57, 0x59, 0x5A, 0x5B}
FLEX_W8 = {0x4E, 0x4F, 0x50, 0x51, 0x52, 0x55, 0x56, 0x58, 0x5C}
FLEX_LOAD = {0x40, 0x49, 0x4E}
FLEX_STORE = {0x41, 0x4A, 0x4F, 0x57, 0x58}
FLEX_RMW = {0x53, 0x54, 0x55, 0x56}
FLEX_DNZ = {0x5B, 0x5C}          # legge, copia l'originale, riscrive decrementato

IMPLICIT_COST = {
    0x0C: 5, 0x0D: 5,           # LDA (BP), STA (BP): MAR, due accessi, due passate
    0x0E: 4, 0x0F: 4,           # LDC (BP), STC (BP)
    0x10: 3, 0x11: 2,           # TCB, TBC
    0x12: 5, 0x13: 4,           # STZ (BP), STZC (BP)
    0x14: 3, 0x15: 3, 0x16: 3,  # ASL, LSR, ASR: due passate
    0x17: 2, 0x18: 2,           # ASLC, LSRC
    0x19: 3, 0x1A: 3,           # PHA, PLA: come JSR e RET sul lato stack
    0x1B: 3, 0x1C: 3,           # PHB, PLB
    0x1D: 3, 0x1E: 3,
    0x1F: 1,                    # WAIT: un ciclo per confine, poi si ferma           # NOT, NEG: due passate col driver di costante: una passata sola
    0x00: 1,                    # NOP
    0x01: 3,                    # RET: MAR, due letture, due passate
    0x02: 5,                    # RTI: pop PC piu' pop F
    0x03: 9,                   # SWI: push F, push PC, vettore
    0x04: 3,                    # JMP BP
    0x05: 5,                    # JSR BP
    0x06: 3, 0x07: 3, 0x08: 3,  # TAB, TBA, TCA
    0x09: 2,                    # TAC
    0x0A: 3, 0x0B: 3,           # ROL, ROR
}


#i costi dello stack in RAM esterna, per il confronto A/B: un push o un pop
#a 16 bit costa un caricamento di MAR piu' due accessi esterni, cioe' tre
#cicli in piu' di quando l'array e' su chip
COSTO_STACK_RAM = {0x01: 6, 0x02: 9, 0x03: 15, 0x05: 8,
                   0x19: 6, 0x1A: 6, 0x1B: 6, 0x1C: 6}
WIDE_STACK_RAM = {0xC4: 10}


def flex_cost(op, fb):
    w = 2 if op in FLEX_W16 else 1
    mode = fb >> 6
    ea = 0 if mode == 0 else 2
    ext = 0 if mode == 0 else w
    if op in FLEX_STORE:
        return 2 + ea + w + w
    if op in FLEX_DNZ:
        return 2 + ea + ext + w + w + w      # copia, decremento, riscrittura
    if op in FLEX_RMW:
        return 2 + ea + ext + w + w
    if op in FLEX_LOAD:
        return 2 + ea + ext + w
    return 2 + ea + ext + w          # aritmetiche, logiche, compare


def wide_cost(op):
    #C6 e C7 costano 2 cicli meno di C0 e C1: un byte solo di dato invece di due,
    #quindi un accesso esterno e una passata di ALU in meno
    return {0xC0: 9, 0xC1: 9, 0xC2: 5, 0xC3: 5, 0xC4: 7, 0xC5: 5,
            0xC6: 7, 0xC7: 7}[op]


class RSCPU:
    def __init__(self, image):
        self.stack_su_chip = True    # False per il confronto A/B
        self.mem = bytearray(65536)
        self.mem[:len(image)] = image
        self.sp_ram = bytearray(64)          # scratchpad, azzerata al reset
        for a in range(64):                  # coerenza scratchpad/RAM al reset
            self.mem[a] = 0
        self.AC = 0
        self.BP = 0
        self.CH = 0
        self.irq_contati = 0
        self.attese = 0
        self.rx = 0
        self.rx_pieno = False
        self.attende_prompt = False
        self.attende_da = 0
        self.ultimo_char = 0
        self.cicli_per_char = 2000   # circa un millisecondo a 2 MHz
        self.stdin = b''
        self.stdin_pos = 0
        self.stdout = bytearray()
        self.cycles = 0
        self.mcycles = 0
        self.icount = 0
        self.PC = self.rd16(0xFFF8)
        self.C = self.V = self.N = self.Z = self.I = 0
        self.SP = 0                  # il primo push va allo slot 31
        self.stk = [0] * 32          # stack su chip, come la scratchpad
        self.port = None
        self.halted = False

    # ---- memoria
    def rd8(self, a):
        a &= 0xFFFF
        if self.stack_su_chip and 0x40 <= a < 0x80:   # area di stack, su chip
            w = self.stk[(a - 0x40) >> 1]
            return (w >> 8) & 0xFF if (a & 1) else w & 0xFF
        if a == 0x8000:                    # dato console in lettura
            self.cycles += 1
            self.carica_rx()
            if self.rx_pieno:
                self.rx_pieno = False      # la lettura libera la linea
                self.ultimo_char = self.mcycles
                return self.rx
            return 0
        if a == 0x8002:                    # stato console
            self.cycles += 1
            self.carica_rx()
            return 1 if self.rx_pieno else 0
        if a < 64:
            return self.sp_ram[a]          # lettura interna, nessun ciclo di bus
        self.cycles += 1
        return self.mem[a]

    def wr8(self, a, v):
        a &= 0xFFFF
        v &= 0xFF
        if a == 0x8000:                    # dato console in scrittura
            self.stdout.append(v & 0xFF)
            if (v & 0xFF) == 62:           # il prompt sblocca chi digita
                self.attende_prompt = False
            self.port = v & 0xFF           # 0x8000 e' anche la porta d'esito
            self.cycles += 1
            return
        self.cycles += 1                   # ogni scrittura esce sul bus
        if a < 64:
            self.sp_ram[a] = v               # snoop: ogni scrittura sotto 64
        if a == 0x8000:
            self.port = v
            return
        if a >= ROM_BASE:
            return                           # ROM: la scrittura si perde
        self.mem[a] = v

    def rd16(self, a):
        return self.rd8(a) | (self.rd8(a + 1) << 8)

    def wr16(self, a, v):
        self.wr8(a, v & 0xFF)
        self.wr8(a + 1, (v >> 8) & 0xFF)

    # scratchpad: gli accessi a 16 bit wrappano modulo 64
    def sp_rd16(self, d):
        return self.sp_ram[d & 63] | (self.sp_ram[(d + 1) & 63] << 8)

    # ---- flag
    def set_nz16(self, r):
        self.N = 1 if r & 0x8000 else 0
        self.Z = 1 if (r & 0xFFFF) == 0 else 0

    def set_nz8(self, r):
        self.N = 1 if r & 0x80 else 0
        self.Z = 1 if (r & 0xFF) == 0 else 0

    def alu16c(self, a, b, sub):
        #con carry in ingresso: ADC somma C, SBC sottrae il prestito
        b2 = (~b) & 0xFFFF if sub else b
        r = a + b2 + self.C
        self.C = 1 if r > 0xFFFF else 0
        r &= 0xFFFF
        sa, sb = a & 0x8000, b2 & 0x8000
        self.V = 1 if (sa == sb and (r & 0x8000) != sa) else 0
        self.set_nz16(r)
        return r

    def alu16(self, a, b, sub):
        b2 = (~b) & 0xFFFF if sub else b
        cin = 1 if sub else 0
        r = a + b2 + cin
        self.C = 1 if r > 0xFFFF else 0
        r &= 0xFFFF
        sa = a & 0x8000
        sb = b2 & 0x8000
        self.V = 1 if (sa == sb and (r & 0x8000) != sa) else 0
        self.set_nz16(r)
        return r

    def alu8(self, a, b, sub):
        b2 = (~b) & 0xFF if sub else b
        cin = 1 if sub else 0
        r = a + b2 + cin
        self.C = 1 if r > 0xFF else 0
        r &= 0xFF
        sa = a & 0x80
        sb = b2 & 0x80
        self.V = 1 if (sa == sb and (r & 0x80) != sa) else 0
        self.set_nz8(r)
        return r

    # ---- stack
    def push16(self, v):
        #discendente: si decrementa e poi si scrive
        self.SP = (self.SP - 1) & 31
        if not self.stack_su_chip:
            self.wr16(0x40 + (self.SP << 1), v)
            return
        self.stk[self.SP] = v & 0xFFFF
        self.mem[0x40 + (self.SP << 1)] = v & 0xFF          # write-through
        self.mem[0x41 + (self.SP << 1)] = (v >> 8) & 0xFF

    def pop16(self):
        if self.stack_su_chip:
            v = self.stk[self.SP]
        else:
            v = self.rd16(0x40 + (self.SP << 1))
        self.SP = (self.SP + 1) & 31
        return v

    # ---- fetch
    def fetch8(self):
        v = self.rd8(self.PC)          # rd8 conta il ciclo, il PC non sta mai
                                       # nella scratchpad
        self.PC = (self.PC + 1) & 0xFFFF
        return v

    # ---- operando flex
    def flex(self, fb, width):
        mode = fb >> 6
        d = fb & 63
        if mode == 0:
            return ('sp', d)
        if mode == 1:
            return ('mem', (self.BP + self.sp_rd16(d)) & 0xFFFF)
        if mode == 2:
            return ('mem', (self.sp_rd16(0) + d) & 0xFFFF)
        return ('mem', (self.sp_rd16(2) + d) & 0xFFFF)

    def flex_rd(self, ref, width):
        kind, a = ref
        if kind == 'sp':
            return self.sp_ram[a] if width == 8 else self.sp_rd16(a)
        return self.rd8(a) if width == 8 else self.rd16(a)

    def flex_wr(self, ref, width, v):
        kind, a = ref
        if kind == 'sp':
            self.wr8(a, v & 0xFF)
            if width == 16:
                self.wr8((a + 1) & 63, (v >> 8) & 0xFF)
        else:
            self.wr8(a, v & 0xFF)
            if width == 16:
                self.wr8(a + 1, (v >> 8) & 0xFF)

    def branch(self, taken, rel):
        if taken:
            self.mcycles += 2              # una passata per meta' del PC
            off = rel - 256 if rel > 127 else rel
            self.PC = (self.PC + off) & 0xFFFF

    def cond(self, cc):
        if cc == 0x0: return True
        if cc == 0x1: return self.Z == 1
        if cc == 0x2: return self.Z == 0
        if cc == 0x3: return self.C == 1
        if cc == 0x4: return self.C == 0
        if cc == 0x5: return self.V == 1
        if cc == 0x6: return self.V == 0
        if cc == 0x7: return self.N == 1
        if cc == 0x8: return self.N == 0
        if cc == 0x9: return (self.N ^ self.V) == 1
        if cc == 0xA: return (self.N ^ self.V) == 0
        if cc == 0xB: return self.CH == 0
        if cc == 0xC: return self.CH != 0
        if cc == 0xD: return self.BP == 0
        if cc == 0xE: return self.BP != 0
        raise Exception('condizione 0xF riservata')

    def carica_rx(self):
        """Il registro di ricezione prende un carattere solo quando e' vuoto.
        Finche' la CPU non lo legge, la linea e' occupata e il carattere
        successivo non arriva: e' l'handshake che una UART fa davvero, ed e'
        il motivo per cui nessun carattere si puo' perdere alla sorgente."""
        if self.rx_pieno or self.stdin_pos >= len(self.stdin):
            return
        #un utente aspetta il prompt per digitare una riga, ma il Ctrl-C lo
        #preme proprio mentre il programma gira: e' l'unico che non attende
        #oltre al prompt, sblocca anche una pausa: davanti a una richiesta di
        #INPUT l'utente capisce di dover digitare senza vedere un '>'. Legarlo
        #al carattere '?' non funziona, perche' anche WHAT? finisce cosi'.
        if (self.attende_prompt and self.stdin[self.stdin_pos] != 3
                and self.mcycles - self.attende_da < 20000):
            return
        self.attende_prompt = False
        self.rx = self.stdin[self.stdin_pos]
        self.stdin_pos += 1
        self.rx_pieno = True
        if self.rx == 13:
            self.attende_prompt = True   # a fine riga si aspetta il prompt
            self.attende_da = self.mcycles

    def irq_pendente(self):
        #il ritmo e' quello di chi digita, non della CPU: senza questo la
        #sorgente riempirebbe la coda piu' in fretta di quanto l'interprete
        #la svuoti. Non e' un cerotto, e' il vincolo fisico della periferica.
        self.carica_rx()
        return (self.rx_pieno
                and self.mcycles - self.ultimo_char >= self.cicli_per_char)

    def step(self):
        #l'interrupt si accetta al confine di istruzione, come dice §7
        if self.I and self.irq_pendente():
            f = (self.N << 4) | (self.I << 3) | (self.Z << 2) | (self.V << 1) | self.C
            self.push16(f)
            self.push16(self.PC)
            self.I = 0
            self.PC = self.rd16(0xFFFC)     # vettore IRQ1
            self.mcycles += 14
            self.irq_contati += 1
            return
        pc0 = self.PC
        op = self.fetch8()
        self.icount += 1

        if op < 0x40:
            if self.stack_su_chip:
                self.mcycles += IMPLICIT_COST.get(op, 1)
            else:
                self.mcycles += COSTO_STACK_RAM.get(op, IMPLICIT_COST.get(op, 1))
        elif op < 0x80:
            self.mcycles += flex_cost(op, self.rd8(self.PC))
            self.cycles -= 1               # la riga sopra non e' un accesso vero
        elif op < 0xC0:
            if op < 0x90:
                self.mcycles += 2          # branch non preso, i due presi aggiungono
            elif op == 0x9E:
                self.mcycles += 3          # DJNZ, il salto preso aggiunge
            elif op in (0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97,
                        0x98, 0x99, 0x9A, 0xA0, 0xA1):
                self.mcycles += 4          # destinazione a 16 bit, due passate
            else:
                self.mcycles += 3          # destinazione a 8 bit
        else:
            if self.stack_su_chip:
                self.mcycles += wide_cost(op)
            else:
                self.mcycles += WIDE_STACK_RAM.get(op, wide_cost(op))

        # ---- classe 00: implicite
        if op == 0x00: return
        if op == 0x01: self.PC = self.pop16(); return
        if op == 0x02:
            self.PC = self.pop16()
            f = (self.stk[self.SP] if self.stack_su_chip
                 else self.rd16(0x40 + (self.SP << 1))) & 0xFF
            self.SP = (self.SP + 1) & 31
            self.C, self.V, self.Z, self.I = f & 1, (f >> 1) & 1, (f >> 2) & 1, (f >> 3) & 1
            self.N = (f >> 4) & 1
            return
        if op == 0x03:
            # SP sta nel nibble alto di F e non viene salvato: la consistenza
            # e' automatica, due slot spinti e due ripresi da RTI
            f = (self.N << 4) | (self.I << 3) | (self.Z << 2) | (self.V << 1) | self.C
            self.push16(f)
            self.push16(self.PC)
            self.I = 0
            self.PC = self.rd16(0xFFFA)
            return
        if op == 0x04: self.PC = self.BP; return
        if op == 0x05: self.push16(self.PC); self.PC = self.BP; return
        if op == 0x06: self.BP = self.AC; return
        if op == 0x07: self.AC = self.BP; self.set_nz16(self.AC); return
        if op == 0x08: self.AC = self.CH; self.set_nz16(self.AC); return
        if op == 0x09: self.CH = self.AC & 0xFF; return
        if op == 0x0C:
            self.AC = self.rd16(self.BP); self.set_nz16(self.AC); return
        if op == 0x0D: self.wr16(self.BP, self.AC); return
        if op == 0x0E: self.CH = self.rd8(self.BP); return
        if op == 0x0F: self.wr8(self.BP, self.CH); return
        if op == 0x10: self.BP = self.CH; return
        if op == 0x11: self.CH = self.BP & 0xFF; return
        if op == 0x12: self.wr16(self.BP, 0); return
        if op == 0x13: self.wr8(self.BP, 0); return
        if op == 0x14:                     # ASL: 0 nel bit 0, bit 15 in C
            r = self.AC << 1
            self.C = (r >> 16) & 1
            self.AC = r & 0xFFFF
            self.set_nz16(self.AC)
            return
        if op == 0x15:                     # LSR: 0 nel bit 15, bit 0 in C
            self.C = self.AC & 1
            self.AC = self.AC >> 1
            self.set_nz16(self.AC)
            return
        if op == 0x16:                     # ASR: il bit 15 si ricopia, bit 0 in C
            self.C = self.AC & 1
            self.AC = (self.AC >> 1) | (self.AC & 0x8000)
            self.set_nz16(self.AC)
            return
        if op == 0x1F:                     # WAIT
            # La CPU si ferma al confine: nessun prelievo e nessun ciclo di
            # bus finche' non arriva una richiesta. Il tempo passa comunque,
            # ed e' il tempo della periferica, non della CPU.
            self.I = 1                     # WAIT abilita: fermarsi mascherati
            if not self.irq_pendente():    # sarebbe un blocco definitivo
                self.attese += 1
                prossimo = self.ultimo_char + self.cicli_per_char
                if self.stdin_pos < len(self.stdin) and prossimo > self.mcycles:
                    self.mcycles = prossimo
                else:
                    self.mcycles += 1      # nessuna sorgente: attesa indefinita
                    self.PC = pc0
            return
        if op == 0x1D:                     # NOT: XOR con la costante 0xFF
            self.AC = (~self.AC) & 0xFFFF
            self.set_nz16(self.AC)
            return
        if op == 0x1E:                     # NEG: 0 - AC, con la costante 0x00
            self.AC = self.alu16(0, self.AC, True)
            return
        if op == 0x19: self.push16(self.AC); return
        if op == 0x1A: self.AC = self.pop16(); self.set_nz16(self.AC); return
        if op == 0x1B: self.push16(self.BP); return
        if op == 0x1C: self.BP = self.pop16(); return
        if op == 0x17:                     # ASLC: scorre CH a sinistra
            r = self.CH << 1
            self.C = (r >> 8) & 1
            self.CH = r & 0xFF
            self.set_nz8(self.CH)
            return
        if op == 0x18:                     # LSRC: scorre CH a destra
            self.C = self.CH & 1
            self.CH = self.CH >> 1
            self.set_nz8(self.CH)
            return
        if op == 0x0A:
            r = (self.AC << 1) | self.C
            self.C = (r >> 16) & 1
            self.AC = r & 0xFFFF
            self.set_nz16(self.AC)
            return
        if op == 0x0B:
            c = self.AC & 1
            self.AC = (self.AC >> 1) | (self.C << 15)
            self.C = c
            self.set_nz16(self.AC)
            return

        # ---- classe 01: flex
        if 0x40 <= op <= 0x7F:
            fb = self.fetch8()
            w8 = op in (0x4E, 0x4F, 0x50, 0x51, 0x52, 0x55, 0x56, 0x58)
            width = 8 if w8 else 16
            ref = self.flex(fb, width)
            if op == 0x40:
                self.AC = self.flex_rd(ref, 16); self.set_nz16(self.AC)
            elif op == 0x41: self.flex_wr(ref, 16, self.AC)
            elif op == 0x42: self.AC = self.alu16(self.AC, self.flex_rd(ref, 16), False)
            elif op == 0x43: self.AC = self.alu16(self.AC, self.flex_rd(ref, 16), True)
            elif op == 0x44: self.alu16(self.AC, self.flex_rd(ref, 16), True)
            elif op == 0x45:
                self.AC &= self.flex_rd(ref, 16); self.set_nz16(self.AC)
            elif op == 0x46:
                self.AC |= self.flex_rd(ref, 16); self.set_nz16(self.AC)
            elif op == 0x47:
                self.AC ^= self.flex_rd(ref, 16); self.set_nz16(self.AC)
            elif op == 0x48: self.set_nz16(self.AC & self.flex_rd(ref, 16))
            elif op == 0x49: self.BP = self.flex_rd(ref, 16)
            elif op == 0x4A: self.flex_wr(ref, 16, self.BP)
            elif op == 0x4B: self.BP = (self.BP + self.flex_rd(ref, 16)) & 0xFFFF
            elif op == 0x4C: self.BP = (self.BP - self.flex_rd(ref, 16)) & 0xFFFF
            elif op == 0x4D: self.alu16(self.BP, self.flex_rd(ref, 16), True)
            elif op == 0x4E: self.CH = self.flex_rd(ref, 8)
            elif op == 0x4F: self.flex_wr(ref, 8, self.CH)
            elif op == 0x50: self.CH = (self.CH + self.flex_rd(ref, 8)) & 0xFF
            elif op == 0x51: self.CH = (self.CH - self.flex_rd(ref, 8)) & 0xFF
            elif op == 0x52: self.alu8(self.CH, self.flex_rd(ref, 8), True)
            elif op == 0x53:
                r = (self.flex_rd(ref, 16) + 1) & 0xFFFF
                self.flex_wr(ref, 16, r); self.set_nz16(r)
            elif op == 0x54:
                r = (self.flex_rd(ref, 16) - 1) & 0xFFFF
                self.flex_wr(ref, 16, r); self.set_nz16(r)
            elif op == 0x55:
                r = (self.flex_rd(ref, 8) + 1) & 0xFF
                self.flex_wr(ref, 8, r); self.set_nz8(r)
            elif op == 0x56:
                r = (self.flex_rd(ref, 8) - 1) & 0xFF
                self.flex_wr(ref, 8, r); self.set_nz8(r)
            elif op == 0x59: self.AC = self.alu16c(self.AC, self.flex_rd(ref, 16), False)
            elif op == 0x5A: self.AC = self.alu16c(self.AC, self.flex_rd(ref, 16), True)
            elif op in (0x5B, 0x5C):
                wd = 8 if op == 0x5C else 16
                old = self.flex_rd(ref, wd)
                if wd == 8: self.CH = old; self.set_nz8(old)
                else: self.AC = old; self.set_nz16(old)
                if old != 0:
                    self.flex_wr(ref, wd, old - 1)
            elif op == 0x57: self.flex_wr(ref, 16, 0)
            elif op == 0x58: self.flex_wr(ref, 8, 0)
            else:
                raise Exception('opcode flex %02X non definito a %04X' % (op, pc0))
            return

        # ---- classe 10: branch e immediati
        if 0x80 <= op <= 0x8F:
            rel = self.fetch8()
            self.branch(self.cond(op & 0xF), rel)
            return
        if 0x90 <= op <= 0xBF:
            k = self.fetch8()
            if op == 0x90: self.AC = k
            elif op == 0x91: self.AC = self.alu16(self.AC, k, False)
            elif op == 0x92: self.AC = self.alu16(self.AC, k, True)
            elif op == 0x93: self.alu16(self.AC, k, True)
            elif op == 0x94: self.AC &= k; self.set_nz16(self.AC)
            elif op == 0x95: self.AC |= k; self.set_nz16(self.AC)
            elif op == 0x96: self.AC ^= k; self.set_nz16(self.AC)
            elif op == 0x97: self.set_nz16(self.AC & k)
            elif op == 0x98: self.BP = (self.BP + k) & 0xFFFF
            elif op == 0x99: self.BP = (self.BP - k) & 0xFFFF
            elif op == 0x9A: self.alu16(self.BP, k, True)
            elif op == 0x9B: self.CH = k
            elif op == 0x9C: self.CH = (self.CH + k) & 0xFF
            elif op == 0x9D: self.alu8(self.CH, k, True)
            elif op == 0x9E:
                self.CH = (self.CH - 1) & 0xFF
                self.branch(self.CH != 0, k)
            elif op == 0xA2: self.CH &= k & 0xFF
            elif op == 0xA3: self.CH |= k & 0xFF
            elif op == 0xA4: self.CH ^= k & 0xFF
            elif op == 0xA0: self.AC = self.alu16c(self.AC, k, False)
            elif op == 0xA1: self.AC = self.alu16c(self.AC, k, True)
            elif op == 0x9F:
                f = (self.I << 3) | (self.Z << 2) | (self.V << 1) | self.C
                f = (f | (k >> 4)) & ~(k & 0xF) & 0xF
                self.C, self.V, self.Z, self.I = f & 1, (f >> 1) & 1, (f >> 2) & 1, (f >> 3) & 1
            else:
                raise Exception('opcode %02X non definito a %04X' % (op, pc0))
            return

        # ---- classe 11: operando a 16 bit
        if op >= 0xC0:
            lo = self.fetch8()
            hi = self.fetch8()
            a = lo | (hi << 8)
            if op == 0xC0: self.AC = self.rd16(a); self.set_nz16(self.AC)
            elif op == 0xC1: self.wr16(a, self.AC)
            elif op == 0xC2: self.AC = a
            elif op == 0xC3: self.PC = a
            elif op == 0xC4: self.push16(self.PC); self.PC = a
            elif op == 0xC6:
                self.CH = self.rd8(a)
            elif op == 0xC7:
                self.wr8(a, self.CH)
            elif op == 0xC5: self.BP = a
            else:
                raise Exception('opcode %02X non definito a %04X' % (op, pc0))
            return

        raise Exception('opcode %02X non definito a %04X' % (op, pc0))

    def run(self, limit):
        seen_pc = None
        for _ in range(limit):
            pc0 = self.PC
            self.step()
            if self.PC == pc0:               # BRA su se stesso: fine
                return True
        return False


def main():
    image = open(sys.argv[1], 'rb').read()
    cpu = RSCPU(image)
    print('reset vector -> %04X' % cpu.PC)
    limit = int(sys.argv[2]) if len(sys.argv) > 2 else 40_000_000
    done = cpu.run(limit)
    print('istruzioni eseguite: %d' % cpu.icount)
    print('cicli di bus:        %d' % cpu.cycles)
    print('cicli macchina:      %d (modello di §8.1)' % cpu.mcycles)
    print('terminato: %s' % ('sì (loop di halt)' if done else 'no, limite raggiunto'))
    print('porta 0x8000 = %s' % ('%02X' % cpu.port if cpu.port is not None else 'mai scritta'))
    print('bin2dec  -> centinaia=%d decine=%d unita=%d' %
          (cpu.rd8(4), cpu.rd8(5), cpu.rd8(6)))
    print("find_treasure -> gt=%d" % cpu.rd16(30))
    print("crivello -> count=%d" % cpu.rd16(32))
    esito = {0xA5: 'TUTTI I TEST PASSATI', 0xE1: 'FALLITO test 1 bin2dec',
             0xE2: 'FALLITO test 2 find_treasure', 0xE3: 'FALLITO test 3 crivello'}
    print(esito.get(cpu.port, 'esito indeterminato'))
    return 0 if cpu.port == 0xA5 else 1


if __name__ == '__main__':
    sys.exit(main())
