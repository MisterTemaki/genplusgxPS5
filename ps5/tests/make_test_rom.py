#!/usr/bin/env python3
"""Builds tiny test ROMs for the host tests, one per system (no game data needed).

Each ROM shows a red backdrop; while the pad's Cross button is held -- Mega Drive B, Master System / Game Gear
button 1 with the port's mapping -- the backdrop turns green. So a de-tiled flip shows whether the whole chain
works: the core's CPU and video for that system, the port's scaler and tiler, and the pad -> core input mapping.

    make_test_rom.py out.<md|gen|bin|sms|gg|32x> [ntsc|pal|sram|mdplus|cdbios|cheat|cdbioscheat|netplay|ra|s32x|frames|lag3|fm]

32x (2.5.0, PicoDrive): the 68000 and both SH-2s: blue over the top half, red below (green while Cross is held).

mdplus: a Mega Drive ROM that asks an MD+ (MegaSD) for CD track 2, looped (tests/make_test_cd.py's tones).
cdbios: a stand-in Sega CD BIOS (save it as bios/bios_CD_U.bin): the picture as above, and the RAM cartridge's
first byte $42, or $FF while Cross is held.
netplay (2.3.0, Mega Drive): pads 1 and 2 (ports A and B): the backdrop is red while pad 1's B is held, green while pad
2's is, both yellow, black when neither; each pass adds the two pads' bytes into RAM ($FF0010, $FF0011), so two
consoles that ran different pads end up with different states.
ra (2.4.0, Mega Drive): RetroAchievements' test game: once a frame the pad's buttons held to RAM $FF0010, a frame counter
to $FF0011, $5A to the battery RAM's second byte; red, green while B is held.
frames (2.6.0, Mega Drive): run-ahead's test game: once a frame (the vertical blank) a frame counter in RAM $FF0011 and the
backdrop one of 8 colours by that counter (red, green, blue, yellow, cyan, magenta, white, black), so a flip shows which
frame it is; the PSG plays 998.7 Hz and the YM2612 440 Hz (channel 1, one operator), on both channels, from the start;
the pad is read every frame into RAM ($FF0012), and while B is held the PSG is silent (so the game's memory and sound follow
the pad).
32x fm (2.6.0): the 32X ROM above, with the YM2612's 440 Hz too; 32x fmpwm: and the 32X's PWM sound, the 68000 writing
two pulse widths in turn to its mono FIFO every pass (a buzz; its FIFO runs empty and full).
lag3 (2.6.0, Mega Drive): a game that answers the pad 3 frames late, as many do: once a frame (the vertical blank) the pad
is read into a delay line in RAM ($FF0020-$FF0023); the backdrop is red, green 3 frames after B is pressed (the frame
that reads it and 3 more), red again 3 frames after it is let go.
cheat (any system), cdbioscheat: the backdrop's colour is read from RAM every frame ($FF0000 on the Mega Drive, $C000 on
the 8-bit systems), where the ROM puts red at boot: a RAM cheat changes the picture's colour.
"""
import struct
import sys


def assemble(base, items):
    """items: bytes, ("label", name), or (opcode_bytes, "label") for an 8-bit relative branch."""
    labels = {}
    pc = base
    for it in items:
        if isinstance(it, tuple) and it[0] == "label":
            labels[it[1]] = pc
        elif isinstance(it, tuple):
            pc += len(it[0]) + 1
        else:
            pc += len(it)
    out = bytearray()
    pc = base
    for it in items:
        if isinstance(it, tuple) and it[0] == "label":
            continue
        if isinstance(it, tuple):
            op, name = it
            target = labels[name]
            off = target - (pc + len(op) + 1)
            assert -128 <= off <= 127, (name, off)
            out += op + bytes([off & 0xFF])
            pc += len(op) + 1
        else:
            out += it
            pc += len(it)
    return bytes(out), labels


def sms(ramcolor=False):
    # Master System: all 32 CRAM entries red (green while button 1 is held), display on.
    items = [
        bytes([0xF3, 0xED, 0x56, 0x31, 0xF0, 0xDF]),  # DI; IM 1; LD SP,$DFF0
        bytes([0x3E, 0x03, 0x32, 0x00, 0xC0]) if ramcolor else b"",  # LD A,$03; LD ($C000),A
        bytes([0x3E, 0x40, 0xD3, 0xBF, 0x3E, 0x81, 0xD3, 0xBF]),  # VDP reg 1 = $40 (display on)
        bytes([0x3E, 0x00, 0xD3, 0xBF, 0x3E, 0x87, 0xD3, 0xBF]),  # VDP reg 7 = 0 (backdrop = colour 16)
        ("label", "loop"),
        bytes([0xDB, 0xDC]),                      # IN A,($DC)
        bytes([0xE6, 0x10]),                      # AND $10   button 1 (0 = pressed)
        bytes([0x3A, 0x00, 0xC0, 0x47]) if ramcolor else bytes([0x06, 0x03]),  # LD A,($C000); LD B,A / LD B,$03 red
        (bytes([0x20]), "write"),                 # JR NZ,write
        bytes([0x06, 0x0C]),                      # LD B,$0C  green
        ("label", "write"),
        bytes([0x3E, 0x00, 0xD3, 0xBF, 0x3E, 0xC0, 0xD3, 0xBF]),  # CRAM address 0
        bytes([0x0E, 0x20]),                      # LD C,32
        ("label", "cram"),
        bytes([0x78, 0xD3, 0xBE]),                # LD A,B; OUT ($BE),A
        bytes([0x0D]), (bytes([0x20]), "cram"),   # DEC C; JR NZ,cram
        (bytes([0x18]), "loop"),
    ]
    code, _ = assemble(0, items)
    rom = bytearray(0x8000)
    rom[0:len(code)] = code
    rom[0x7FF0:0x7FF8] = b"TMR SEGA"
    rom[0x7FFF] = 0x4C  # SMS export, 32 KiB
    return bytes(rom)


def md_netplay():
    code = bytes.fromhex(
        "41F900C00004"      # lea $C00004,a0      VDP control
        "43F900C00000"      # lea $C00000,a1      VDP data
        "30BC8004"          # move.w #$8004,(a0)  mode 1
        "30BC8144"          # move.w #$8144,(a0)  mode 2: display on, mode 5
        "30BC8700"          # move.w #$8700,(a0)  backdrop: palette 0, colour 0
        "13FC004000A10009"  # move.b #$40,$A10009 port A: TH is an output
        "13FC004000A1000B"  # move.b #$40,$A1000B port B: TH is an output
        "42B900FF0010"      # clr.l $FF0010
    )
    loop = len(code)
    code += bytes.fromhex(
        "13FC004000A10003"  # move.b #$40,$A10003 port A: TH high
        "13FC004000A10005"  # move.b #$40,$A10005 port B: TH high
        "4E714E71"          # nop; nop
        "103900A10003"      # move.b $A10003,d0   pad 1
        "163900A10005"      # move.b $A10005,d3   pad 2
        "D13900FF0010"      # add.b d0,$FF0010
        "D73900FF0011"      # add.b d3,$FF0011
        "7200"              # moveq #0,d1         black
        "08000004"          # btst #4,d0          pad 1's B
        "6604"              # bne.s +4
        "0041000E"          # or.w #$000E,d1      red
        "08030004"          # btst #4,d3          pad 2's B
        "6604"              # bne.s +4
        "004100E0"          # or.w #$00E0,d1      green
        "20BCC0000000"      # move.l #$C0000000,(a0)  CRAM write, address 0
        "3281"              # move.w d1,(a1)
    )
    disp = loop - (len(code) + 2)
    code += bytes([0x60, disp & 0xFF])  # bra.s loop
    rom = bytearray([0xFF] * 0x20000)
    struct.pack_into(">II", rom, 0, 0x00FFFE00, 0x00000200)
    for v in range(2, 64):
        struct.pack_into(">I", rom, v * 4, 0x00000200)
    rom[0x100:0x200] = b" " * 0x100
    rom[0x100:0x110] = b"SEGA MEGA DRIVE "
    rom[0x120:0x150] = b"GENESIS PLUS GX PS5 NETPLAY".ljust(48)
    rom[0x150:0x180] = b"GENESIS PLUS GX PS5 NETPLAY".ljust(48)
    rom[0x180:0x18E] = b"GM 00000000-01"
    struct.pack_into(">II", rom, 0x1A0, 0, len(rom) - 1)
    struct.pack_into(">II", rom, 0x1A8, 0xFF0000, 0xFFFFFF)
    rom[0x1F0:0x1F3] = b"JUE"
    rom[0x200:0x200 + len(code)] = code
    return bytes(rom)


def md_ra():
    # RetroAchievements (2.4.0): once a frame (the VDP's vertical blank, start to end) the pad's pressed buttons go to RAM
    # $FF0010 (bit 4 = B), a frame counter to $FF0011, and $5A to the battery RAM's second byte ($200001); the picture as
    # md()'s, red, green while B is held. Genesis Plus GX keeps the 68000's RAM in 16-bit words, its bytes swapped: RA
    # addresses $0011 (the pad), $0010 (the counter), and $010001 for the battery RAM's byte.
    head = bytes.fromhex(
        "41F900C00004"      # lea $C00004,a0      VDP control
        "43F900C00000"      # lea $C00000,a1      VDP data
        "30BC8004"          # move.w #$8004,(a0)  mode 1
        "30BC8144"          # move.w #$8144,(a0)  mode 2: display on, mode 5
        "30BC8700"          # move.w #$8700,(a0)  backdrop: palette 0, colour 0
        "13FC004000A10009"  # move.b #$40,$A10009 port A: TH is an output
        "42B900FF0010"      # clr.l $FF0010
    )
    wait_in = bytes.fromhex("3810" "08040003")   # move.w (a0),d4; btst #3,d4 (in the vertical blank?)
    body = bytes.fromhex(
        "13FC004000A10003"  # move.b #$40,$A10003 TH high
        "4E714E71"          # nop; nop
        "103900A10003"      # move.b $A10003,d0
        "1A00"              # move.b d0,d5
        "4605"              # not.b d5
        "0205003F"          # andi.b #$3F,d5      the buttons held, 1 = held
        "13C500FF0010"      # move.b d5,$FF0010
        "523900FF0011"      # addq.b #1,$FF0011
        "13FC005A00200001"  # move.b #$5A,$200001 battery RAM
        "323C000E"          # move.w #$000E,d1    red
        "08000004"          # btst #4,d0          B
        "6604"              # bne.s write
        "323C00E0"          # move.w #$00E0,d1    green
        # write:
        "20BCC0000000"      # move.l #$C0000000,(a0)  CRAM write, address 0
        "3281"              # move.w d1,(a1)
    )
    code = bytearray(head)
    loop = len(code)
    code += wait_in + bytes([0x67, (loop - (len(code) + len(wait_in) + 2)) & 0xFF])  # beq.s: not yet, again
    wait2 = len(code)
    code += wait_in + bytes([0x66, (wait2 - (len(code) + len(wait_in) + 2)) & 0xFF])  # bne.s: still in it
    code += body
    code += bytes([0x60, (loop - (len(code) + 2)) & 0xFF])  # bra.s loop
    rom = bytearray([0xFF] * 0x20000)
    struct.pack_into(">II", rom, 0, 0x00FFFE00, 0x00000200)
    for v in range(2, 64):
        struct.pack_into(">I", rom, v * 4, 0x00000200)
    rom[0x100:0x200] = b" " * 0x100
    rom[0x100:0x110] = b"SEGA MEGA DRIVE "
    rom[0x120:0x150] = b"GENESIS PLUS GX PS5 RA TEST".ljust(48)
    rom[0x150:0x180] = b"GENESIS PLUS GX PS5 RA TEST".ljust(48)
    rom[0x180:0x18E] = b"GM 00000000-02"
    struct.pack_into(">II", rom, 0x1A0, 0, len(rom) - 1)
    struct.pack_into(">II", rom, 0x1A8, 0xFF0000, 0xFFFFFF)
    rom[0x1B0:0x1B4] = b"RA\xf8\x20"  # backup RAM, odd bytes
    struct.pack_into(">II", rom, 0x1B4, 0x200001, 0x20FFFF)
    rom[0x1F0:0x1F3] = b"JUE"
    rom[0x200:0x200 + len(code)] = code
    return bytes(rom)


def ym2612_tone():
    # 68000 code (2.6.0): the Z80 out of reset and its bus taken (the 68000 reaches the YM2612 through the Z80's area),
    # then the YM2612's channel 1 set to one operator (the 4th: algorithm 7, the other three silent) at 440 Hz (block 4,
    # F-number 1083), keyed on, and the Z80's bus given back
    code = bytes.fromhex(
        "33FC010000A11200"  # move.w #$0100,$A11200  Z80 reset off
        "33FC010000A11100"  # move.w #$0100,$A11100  Z80 bus request
        "0839000000A11100"  # wait: btst #0,$A11100
        "66F6"              # bne.s wait          (until granted)
    )
    regs = [(0x22, 0), (0x27, 0), (0x28, 0), (0x2B, 0)]
    regs += [(r, 0x01) for r in (0x30, 0x34, 0x38, 0x3C)]          # DT 0, MUL 1
    regs += [(0x40, 0x7F), (0x44, 0x7F), (0x48, 0x7F), (0x4C, 0)]  # TL: only the 4th operator sounds
    regs += [(r, 0x1F) for r in (0x50, 0x54, 0x58, 0x5C)]          # AR 31
    regs += [(r, 0) for r in (0x60, 0x64, 0x68, 0x6C, 0x70, 0x74, 0x78, 0x7C, 0x90, 0x94, 0x98, 0x9C)]
    regs += [(r, 0x0F) for r in (0x80, 0x84, 0x88, 0x8C)]          # SL 0, RR 15
    regs += [(0xB0, 0x07), (0xB4, 0xC0), (0xA4, 0x24), (0xA0, 0x3B), (0x28, 0xF0)]
    for r, v in regs:
        code += bytes.fromhex("13FC00%02X00A04000" "4E71" "13FC00%02X00A04001" "4E71" % (r, v))
    code += bytes.fromhex("33FC000000A11100")  # move.w #0,$A11100  the bus back to the Z80
    return code


def md_frames():
    # run-ahead (2.6.0): md_ra()'s frame loop, the backdrop's colour from the frame counter (8 colours), and a PSG tone
    head = bytes.fromhex(
        "41F900C00004"      # lea $C00004,a0      VDP control
        "43F900C00000"      # lea $C00000,a1      VDP data
        "30BC8004"          # move.w #$8004,(a0)  mode 1
        "30BC8144"          # move.w #$8144,(a0)  mode 2: display on, mode 5
        "30BC8700"          # move.w #$8700,(a0)  backdrop: palette 0, colour 0
        "42B900FF0010"      # clr.l $FF0010
        "13FC004000A10009"  # move.b #$40,$A10009 port A: TH is an output
        # the PSG's tone 0 at 3579545 / (32 * 112) = 998.7 Hz, full volume
        "13FC008000C00011"  # move.b #$80,$C00011
        "13FC000700C00011"  # move.b #$07,$C00011
        "13FC009000C00011"  # move.b #$90,$C00011
    ) + ym2612_tone()
    wait_in = bytes.fromhex("3810" "08040003")   # move.w (a0),d4; btst #3,d4 (in the vertical blank?)
    code = bytearray(head)
    loop = len(code)
    code += wait_in + bytes([0x67, (loop - (len(code) + len(wait_in) + 2)) & 0xFF])  # beq.s: not yet, again
    wait2 = len(code)
    code += wait_in + bytes([0x66, (wait2 - (len(code) + len(wait_in) + 2)) & 0xFF])  # bne.s: still in it
    code += bytes.fromhex(
        "523900FF0011"      # addq.b #1,$FF0011   the frame counter
        "13FC004000A10003"  # move.b #$40,$A10003 TH high
        "4E714E71"          # nop; nop
        "103900A10003"      # move.b $A10003,d0   the pad (bit 4: B, 0 = held)
        "13C000FF0012"      # move.b d0,$FF0012
        "7490"              # moveq #-$70,d2      the PSG's tone 0 volume: loudest ($90)
        "08000004"          # btst #4,d0
        "6602"              # bne.s +2
        "749F"              # moveq #-$61,d2      silent ($9F) while B is held
        "13C200C00011"      # move.b d2,$C00011
        "7200"              # moveq #0,d1
        "123900FF0011"      # move.b $FF0011,d1
        "02410007"          # andi.w #7,d1
        "D241"              # add.w d1,d1
    )
    lea_at = len(code)
    code += bytes.fromhex("45FA0000")  # lea table(pc),a2 (its displacement set below)
    code += bytes.fromhex(
        "32321000"          # move.w 0(a2,d1.w),d1
        "20BCC0000000"      # move.l #$C0000000,(a0)  CRAM write, address 0
        "3281"              # move.w d1,(a1)
    )
    code += bytes([0x60, (loop - (len(code) + 2)) & 0xFF])  # bra.s loop
    if len(code) % 2:
        code += b"\x4e"
    table = len(code)
    struct.pack_into(">h", code, lea_at + 2, table - (lea_at + 2))
    for c in (0x000E, 0x00E0, 0x0E00, 0x00EE, 0x0EE0, 0x0E0E, 0x0EEE, 0x0000):
        code += struct.pack(">H", c)
    rom = bytearray([0xFF] * 0x20000)
    struct.pack_into(">II", rom, 0, 0x00FFFE00, 0x00000200)
    for v in range(2, 64):
        struct.pack_into(">I", rom, v * 4, 0x00000200)
    rom[0x100:0x200] = b" " * 0x100
    rom[0x100:0x110] = b"SEGA MEGA DRIVE "
    rom[0x120:0x150] = b"GENESIS PLUS GX PS5 FRAMES".ljust(48)
    rom[0x150:0x180] = b"GENESIS PLUS GX PS5 FRAMES".ljust(48)
    rom[0x180:0x18E] = b"GM 00000000-03"
    struct.pack_into(">II", rom, 0x1A0, 0, len(rom) - 1)
    struct.pack_into(">II", rom, 0x1A8, 0xFF0000, 0xFFFFFF)
    rom[0x1F0:0x1F3] = b"JUE"
    rom[0x200:0x200 + len(code)] = code
    return bytes(rom)


def md_lag3():
    # run-ahead (2.6.0): md_ra()'s frame loop; the pad's byte goes through a 3-frame delay line, the colour from its end
    head = bytes.fromhex(
        "41F900C00004"      # lea $C00004,a0      VDP control
        "43F900C00000"      # lea $C00000,a1      VDP data
        "30BC8004"          # move.w #$8004,(a0)  mode 1
        "30BC8144"          # move.w #$8144,(a0)  mode 2: display on, mode 5
        "30BC8700"          # move.w #$8700,(a0)  backdrop: palette 0, colour 0
        "13FC004000A10009"  # move.b #$40,$A10009 port A: TH is an output
        "23FCFFFFFFFF00FF0020"  # move.l #-1,$FF0020  the delay line: nothing held
    )
    wait_in = bytes.fromhex("3810" "08040003")   # move.w (a0),d4; btst #3,d4 (in the vertical blank?)
    body = bytes.fromhex(
        "13FC004000A10003"  # move.b #$40,$A10003 TH high
        "4E714E71"          # nop; nop
        "103900A10003"      # move.b $A10003,d0   the pad (bit 4: B, 0 = held)
        "13F900FF002200FF0023"  # move.b $FF0022,$FF0023
        "13F900FF002100FF0022"  # move.b $FF0021,$FF0022
        "13F900FF002000FF0021"  # move.b $FF0020,$FF0021
        "13C000FF0020"      # move.b d0,$FF0020
        "323C000E"          # move.w #$000E,d1    red
        "0839000400FF0023"  # btst #4,$FF0023     B, 3 frames before
        "6604"              # bne.s write
        "323C00E0"          # move.w #$00E0,d1    green
        # write:
        "20BCC0000000"      # move.l #$C0000000,(a0)  CRAM write, address 0
        "3281"              # move.w d1,(a1)
    )
    code = bytearray(head)
    loop = len(code)
    code += wait_in + bytes([0x67, (loop - (len(code) + len(wait_in) + 2)) & 0xFF])  # beq.s: not yet, again
    wait2 = len(code)
    code += wait_in + bytes([0x66, (wait2 - (len(code) + len(wait_in) + 2)) & 0xFF])  # bne.s: still in it
    code += body
    code += bytes([0x60, (loop - (len(code) + 2)) & 0xFF])  # bra.s loop
    rom = bytearray([0xFF] * 0x20000)
    struct.pack_into(">II", rom, 0, 0x00FFFE00, 0x00000200)
    for v in range(2, 64):
        struct.pack_into(">I", rom, v * 4, 0x00000200)
    rom[0x100:0x200] = b" " * 0x100
    rom[0x100:0x110] = b"SEGA MEGA DRIVE "
    rom[0x120:0x150] = b"GENESIS PLUS GX PS5 LAG3".ljust(48)
    rom[0x150:0x180] = b"GENESIS PLUS GX PS5 LAG3".ljust(48)
    rom[0x180:0x18E] = b"GM 00000000-04"
    struct.pack_into(">II", rom, 0x1A0, 0, len(rom) - 1)
    struct.pack_into(">II", rom, 0x1A8, 0xFF0000, 0xFFFFFF)
    rom[0x1F0:0x1F3] = b"JUE"
    rom[0x200:0x200 + len(code)] = code
    return bytes(rom)


def md(region, sram=False, mdplus=False, cdram=False, ramcolor=False):
    # Mega Drive (68000, big endian): backdrop = CRAM colour 0, red; green while B is held (pad port A, TH high:
    # bit 4 = B, 0 = pressed). No TMSS: the core boots the cartridge directly.
    code = bytes.fromhex(
        "41F900C00004"      # lea $C00004,a0      VDP control
        "43F900C00000"      # lea $C00000,a1      VDP data
        "30BC8004"          # move.w #$8004,(a0)  mode 1
        "30BC8144"          # move.w #$8144,(a0)  mode 2: display on, mode 5
        "30BC8700"          # move.w #$8700,(a0)  backdrop: palette 0, colour 0
        "13FC004000A10009"  # move.b #$40,$A10009 port A: TH is an output
    )
    if ramcolor:
        code += bytes.fromhex("33FC000E00FF0000")  # move.w #$000E,$FF0000   red, in RAM
    if mdplus:
        # MD+ (MegaSD): open the overlay, then "play track 2 and loop" (command $12): the test disc's tones
        code += bytes.fromhex(
            "33FCCD540003F7FA"  # move.w #$CD54,$03F7FA
            "33FC12020003F7FE"  # move.w #$1202,$03F7FE
        )
    if cdram:
        # a stand-in Sega CD BIOS: the 512 KiB backup RAM cartridge (Mode 2), write-enabled
        code += bytes.fromhex("13FC0001007FFFFF")  # move.b #1,$7FFFFF
    loop = len(code)  # offset of "loop" in code
    code += bytes.fromhex(
        # loop:
        "13FC004000A10003"  # move.b #$40,$A10003 TH high
        "4E714E71"          # nop; nop
        "103900A10003"      # move.b $A10003,d0
    )
    if sram or cdram:
        # battery RAM: $42 at $200001 every frame, or $FF (the game "erases its save") while B is held; with cdram,
        # the same at $600001: the Sega CD RAM cartridge's first byte
        code += bytes.fromhex(
            "143C0042"          # move.b #$42,d2
            "08000004"          # btst #4,d0          B
            "6604"              # bne.s keep
            "143C00FF"          # move.b #$FF,d2
            # keep:
        )
        code += bytes.fromhex("13C200600001" if cdram else "13C200200001")  # move.b d2,$600001 / $200001
    # move.w $FF0000,d1: the colour in RAM / move.w #$000E,d1: red (0000 BBB0 GGG0 RRR0)
    code += bytes.fromhex("323900FF0000" if ramcolor else "323C000E")
    code += bytes.fromhex(
        "08000004"          # btst #4,d0          B
        "6604"              # bne.s write
        "323C00E0"          # move.w #$00E0,d1    green
        # write:
        "20BCC0000000"      # move.l #$C0000000,(a0)  CRAM write, address 0
        "3281"              # move.w d1,(a1)
    )
    disp = loop - (len(code) + 2)
    code += bytes([0x60, disp & 0xFF])  # bra.s loop
    rom = bytearray([0xFF] * 0x20000)
    struct.pack_into(">II", rom, 0, 0x00FFFE00, 0x00000200)
    for v in range(2, 64):
        struct.pack_into(">I", rom, v * 4, 0x00000200)
    rom[0x100:0x200] = b" " * 0x100
    rom[0x100:0x110] = b"SEGA MEGA DRIVE "
    rom[0x120:0x150] = b"GENESIS PLUS GX PS5 TEST".ljust(48)
    rom[0x150:0x180] = b"GENESIS PLUS GX PS5 TEST".ljust(48)
    rom[0x180:0x18E] = b"GM 00000000-00"
    struct.pack_into(">II", rom, 0x1A0, 0, len(rom) - 1)
    struct.pack_into(">II", rom, 0x1A8, 0xFF0000, 0xFFFFFF)
    if sram:
        rom[0x1B0:0x1B4] = b"RA\xf8\x20"  # backup RAM, odd bytes
        struct.pack_into(">II", rom, 0x1B4, 0x200001, 0x20FFFF)
    rom[0x1F0:0x1F3] = b"E  " if region == "pal" else b"JUE"
    rom[0x200:0x200 + len(code)] = code
    return bytes(rom)


def gg(ramcolor=False):
    # Game Gear: 12-bit colours, two bytes each (----BBBB GGGGRRRR): all 32 red, green while button 1 is held.
    items = [
        bytes([0xF3, 0xED, 0x56, 0x31, 0xF0, 0xDF]),  # DI; IM 1; LD SP,$DFF0
        bytes([0x3E, 0x0F, 0x32, 0x00, 0xC0]) if ramcolor else b"",  # LD A,$0F; LD ($C000),A
        bytes([0x3E, 0x40, 0xD3, 0xBF, 0x3E, 0x81, 0xD3, 0xBF]),  # VDP reg 1 = $40 (display on)
        bytes([0x3E, 0x00, 0xD3, 0xBF, 0x3E, 0x87, 0xD3, 0xBF]),  # VDP reg 7 = 0
        ("label", "loop"),
        bytes([0xDB, 0xDC]),                      # IN A,($DC)
        bytes([0xE6, 0x10]),                      # AND $10   button 1 (0 = pressed)
        bytes([0x3A, 0x00, 0xC0, 0x47]) if ramcolor else bytes([0x06, 0x0F]),  # LD A,($C000); LD B,A / LD B,$0F red
        (bytes([0x20]), "write"),                 # JR NZ,write
        bytes([0x06, 0xF0]),                      # LD B,$F0  green
        ("label", "write"),
        bytes([0x3E, 0x00, 0xD3, 0xBF, 0x3E, 0xC0, 0xD3, 0xBF]),  # CRAM address 0
        bytes([0x0E, 0x20]),                      # LD C,32
        ("label", "cram"),
        bytes([0x78, 0xD3, 0xBE, 0x3E, 0x00, 0xD3, 0xBE]),  # LD A,B; OUT ($BE),A; LD A,0; OUT ($BE),A
        bytes([0x0D]), (bytes([0x20]), "cram"),   # DEC C; JR NZ,cram
        (bytes([0x18]), "loop"),
    ]
    code, _ = assemble(0, items)
    rom = bytearray(0x8000)
    rom[0:len(code)] = code
    rom[0x7FF0:0x7FF8] = b"TMR SEGA"
    rom[0x7FFF] = 0x6C  # Game Gear export, 32 KiB
    return bytes(rom)


class Sh2:
    """A tiny SH-2 assembler (big endian, 16-bit instructions) for the 32X test program: labels, PC-relative literals
    and the few instructions it uses."""

    def __init__(self, base):
        self.base = base
        self.items = []  # (kind, ...)

    def op(self, word):
        self.items.append(("op", word))

    def label(self, name):
        self.items.append(("label", name))

    def ref(self, kind, rn, name):  # "movl"/"movw" @(disp,PC),Rn; "bf"/"bt"/"bra" label
        self.items.append((kind, rn, name))

    def align4(self):
        self.items.append(("align4",))

    def long(self, value):
        self.items.append(("long", value))

    def word(self, value):
        self.items.append(("word", value))

    def build(self):
        labels, pc = {}, self.base
        for it in self.items:
            if it[0] == "label":
                labels[it[1]] = pc
            elif it[0] == "align4":
                pc = (pc + 3) & ~3
            elif it[0] == "long":
                pc += 4
            else:
                pc += 2
        out, pc = bytearray(), self.base
        for it in self.items:
            kind = it[0]
            if kind == "label":
                continue
            if kind == "align4":
                while pc & 3:
                    out += b"\x00\x09"  # nop
                    pc += 2
                continue
            if kind == "long":
                out += struct.pack(">I", it[1])
                pc += 4
                continue
            if kind == "word" or kind == "op":
                out += struct.pack(">H", it[1])
                pc += 2
                continue
            target = labels[it[2]]
            if kind == "movl":
                disp = (target - ((pc & ~3) + 4)) // 4
                assert target % 4 == 0 and 0 <= disp <= 255, (it, disp)
                word = 0xD000 | (it[1] << 8) | disp
            elif kind == "movw":
                disp = (target - (pc + 4)) // 2
                assert 0 <= disp <= 255, (it, disp)
                word = 0x9000 | (it[1] << 8) | disp
            elif kind in ("bf", "bt"):
                disp = (target - (pc + 4)) // 2
                assert -128 <= disp <= 127, (it, disp)
                word = (0x8B00 if kind == "bf" else 0x8900) | (disp & 0xFF)
            elif kind == "bra":
                disp = (target - (pc + 4)) // 2
                assert -2048 <= disp <= 2047, (it, disp)
                word = 0xA000 | (disp & 0xFFF)
            else:
                raise ValueError(kind)
            out += struct.pack(">H", word)
            pc += 2
        return bytes(out)


def s32x(fm=False, pwm=False):
    # 32X (2.5.0, PicoDrive): the 68000 starts the 32X (adapter control: FM, RES, ADEN) and then, from the 32X's cartridge
    # window ($880000), puts the pad's B into communication port 6 ($A1512C) every pass. The master SH-2 (started by the
    # 32X's boot code at the header's $3E0 address) draws a packed-pixel frame: the top 112 lines palette colour 1
    # (blue), the rest colour 2, which it keeps red, or green while port 6 says B is held. So a de-tiled flip shows
    # blue over red (green while Cross is held): both CPUs, the 32X frame buffer and palette, and the pad. The PSG plays
    # a 998.7 Hz square wave on both channels: the sound. For RetroAchievements the 68000 also keeps B in its RAM's word
    # $FF0010 (1 while held) and the master SH-2 writes $5A5A to the 32X's SDRAM at $06000100 (RA $010100, $010101).
    MOV_I = lambda n, imm: 0xE000 | (n << 8) | (imm & 0xFF)
    MOVW_ST = lambda n, m: 0x2001 | (n << 8) | (m << 4)        # mov.w Rm,@Rn
    ADD_I = lambda n, imm: 0x7000 | (n << 8) | (imm & 0xFF)
    DT = lambda n: 0x4010 | (n << 8)
    R0_DISP_RN = lambda n, disp: 0x8100 | (n << 4) | (disp // 2)  # mov.w R0,@(disp,Rn)
    R0_GBR_ST = lambda disp: 0xC100 | (disp // 2)               # mov.w R0,@(disp,GBR)
    GBR_LD_R0 = lambda disp: 0xC500 | (disp // 2)               # mov.w @(disp,GBR),R0
    TST_I = lambda imm: 0xC800 | imm
    NOP = 0x0009

    a = Sh2(0x02000800)
    a.ref("movl", 1, "fb")           # r1 = frame buffer: the line table
    a.ref("movw", 3, "w100")         # lines 0..111: the line at word $100
    a.op(MOV_I(5, 112))
    a.label("la"); a.op(MOVW_ST(1, 3)); a.op(ADD_I(1, 2)); a.op(DT(5)); a.ref("bf", 0, "la")
    a.ref("movw", 3, "w200")         # lines 112..223: the line at word $200
    a.op(MOV_I(5, 112))
    a.label("lb"); a.op(MOVW_ST(1, 3)); a.op(ADD_I(1, 2)); a.op(DT(5)); a.ref("bf", 0, "lb")
    a.ref("movl", 1, "fb200")        # word $100: 320 pixels of colour 1
    a.ref("movw", 3, "w0101")
    a.ref("movw", 5, "w160")
    a.label("lc"); a.op(MOVW_ST(1, 3)); a.op(ADD_I(1, 2)); a.op(DT(5)); a.ref("bf", 0, "lc")
    a.ref("movl", 1, "fb400")        # word $200: 320 pixels of colour 2
    a.ref("movw", 3, "w0202")
    a.ref("movw", 5, "w160")
    a.label("ld"); a.op(MOVW_ST(1, 3)); a.op(ADD_I(1, 2)); a.op(DT(5)); a.ref("bf", 0, "ld")
    a.ref("movl", 1, "pal")          # the palette: 1 blue, 2 red
    a.ref("movw", 0, "blue"); a.op(R0_DISP_RN(1, 2))
    a.ref("movw", 0, "red"); a.op(R0_DISP_RN(1, 4))
    a.ref("movl", 6, "sdram")        # $5A5A in the SDRAM (through the cache-through address)
    a.ref("movw", 7, "w5a5a"); a.op(MOVW_ST(6, 7))
    a.op(MOV_I(0, 1)); a.op(R0_GBR_ST(0x10A))  # frame buffer select 1: shown now (blank mode)
    a.op(MOV_I(0, 1)); a.op(R0_GBR_ST(0x100))  # bitmap mode: packed pixel
    a.label("main")
    a.op(GBR_LD_R0(0x2C))            # communication port 6, from the 68000
    a.op(TST_I(1))
    a.ref("bt", 0, "notheld")
    a.ref("movw", 0, "green")
    a.ref("bra", 0, "store"); a.op(NOP)
    a.label("notheld")
    a.ref("movw", 0, "red")
    a.label("store")
    a.op(R0_DISP_RN(1, 4))
    a.ref("bra", 0, "main"); a.op(NOP)
    a.label("slave")                 # the slave SH-2 waits
    a.ref("bra", 0, "slave"); a.op(NOP)
    a.align4()
    a.label("fb"); a.long(0x24000000)
    a.label("fb200"); a.long(0x24000200)
    a.label("fb400"); a.long(0x24000400)
    a.label("pal"); a.long(0x20004200)
    a.label("sdram"); a.long(0x26000100)
    for name, v in (("w100", 0x100), ("w200", 0x200), ("w0101", 0x0101), ("w0202", 0x0202), ("w160", 160), ("w5a5a", 0x5A5A),
                    ("blue", 0x7C00), ("red", 0x001F), ("green", 0x03E0)):
        a.label(name); a.word(v)
    sh2 = a.build()
    slave = 0x02000800 + sh2.index(struct.pack(">HH", 0xAFFE, NOP))  # bra <self>; nop

    m68k = bytes.fromhex(
        "46FC2700"          # move.w #$2700,sr
        "33FC800300A15100"  # move.w #$8003,$A15100   FM (the SH-2s own the 32X video), RES off, ADEN: the 32X on
        "4EF900880312"      # jmp $880312             on, from the 32X's cartridge window
        # $312:
        "41F900C00004"      # lea $C00004,a0      VDP control
        "30BC8004"          # move.w #$8004,(a0)  mode 1
        "30BC8144"          # move.w #$8144,(a0)  mode 2: display on, mode 5
        "13FC004000A10009"  # move.b #$40,$A10009 port A: TH is an output
        # the PSG's tone 0 at 3579545 / (32 * 112) = 998.7 Hz, full volume (the sound, through PicoDrive)
        "13FC008000C00011"  # move.b #$80,$C00011  tone 0, period's low 4 bits: 0
        "13FC000700C00011"  # move.b #$07,$C00011  its high 6 bits: 7 (112)
        "13FC009000C00011"  # move.b #$90,$C00011  volume 0: loudest
    ) + (bytes.fromhex("4EB900882000") if fm else b"") + (bytes.fromhex(  # fm: jsr $882000 (ym2612_tone, at $2000)
        "33FC041600A15132"  # move.w #1046,$A15132  pwm: the PWM's cycle (about 22 kHz)
        "33FC000500A15130"  # move.w #$0005,$A15130 left from L, right from R
        "343C0100"          # move.w #$0100,d2     the pulse width
    ) if pwm else b"") + bytes.fromhex(
        # loop:
        "13FC004000A10003"  # move.b #$40,$A10003 TH high
        "4E714E71"          # nop; nop
        "103900A10003"      # move.b $A10003,d0
        "7200"              # moveq #0,d1
        "08000004"          # btst #4,d0          B (0 = pressed)
        "6602"              # bne.s write
        "7201"              # moveq #1,d1
        # write:
        "33C100A1512C"      # move.w d1,$A1512C   communication port 6
        "33C100FF0010"      # move.w d1,$FF0010   and the 68000's RAM (RetroAchievements)
    ) + (bytes.fromhex(
        "0A420300"          # eori.w #$0300,d2     pwm: $100, $200 in turn
        "33C200A15138"      # move.w d2,$A15138    to the mono FIFO
    ) if pwm else b"") + bytes.fromhex(
        "6000"              # bra.s loop (its displacement set below)
    )
    assert m68k[0x12:0x18] == bytes.fromhex("41F900C00004")
    loop = m68k.index(bytes.fromhex("13FC004000A10003"))  # offset of "loop" in m68k

    m68k = m68k[:-1] + bytes([(loop - len(m68k)) & 0xFF])
    rom = bytearray([0xFF] * 0x20000)
    struct.pack_into(">II", rom, 0, 0x00FFFE00, 0x00000300)
    for v in range(2, 64):
        struct.pack_into(">I", rom, v * 4, 0x00000300)
    rom[0x100:0x200] = b" " * 0x100
    rom[0x100:0x110] = b"SEGA 32X        "
    rom[0x120:0x150] = b"GENESIS PLUS GX PS5 32X TEST".ljust(48)
    rom[0x150:0x180] = b"GENESIS PLUS GX PS5 32X TEST".ljust(48)
    rom[0x180:0x18E] = b"GM 00000000-00"
    struct.pack_into(">II", rom, 0x1A0, 0, len(rom) - 1)
    struct.pack_into(">II", rom, 0x1A8, 0xFF0000, 0xFFFFFF)
    rom[0x1F0:0x1F3] = b"JUE"
    assert 0x300 + len(m68k) <= 0x3C0
    rom[0x300:0x300 + len(m68k)] = m68k
    if fm:
        rom[0x2000:0x2000 + len(ym2612_tone()) + 2] = ym2612_tone() + bytes.fromhex("4E75")  # ... rts
    # the 32X header: no initial data to copy (the SH-2 code runs from the cartridge), the start addresses, the VBRs
    rom[0x3C0:0x3D0] = b"MARS CHECK MODE "
    struct.pack_into(">8I", rom, 0x3D0, 0, 0, 0, 0, 0x02000800, slave, 0x02000000, 0x02000000)
    assert 0x800 + len(sh2) <= 0x2000
    rom[0x800:0x800 + len(sh2)] = sh2
    return bytes(rom)


def main():
    out = sys.argv[1]
    region = sys.argv[2] if len(sys.argv) > 2 else "ntsc"
    ext = out.rsplit(".", 1)[-1].lower()
    def mega():
        if region == "sram":
            return md("ntsc", sram=True)
        if region == "mdplus":
            return md("ntsc", mdplus=True)
        if region == "cdbios":
            return md("ntsc", cdram=True)
        if region == "cheat":
            return md("ntsc", ramcolor=True)
        if region == "cdbioscheat":
            return md("ntsc", cdram=True, ramcolor=True)
        if region == "netplay":
            return md_netplay()
        if region == "ra":
            return md_ra()
        if region == "s32x":
            return s32x()  # a 32X ROM named like a Mega Drive one (2.5.0)
        if region == "frames":
            return md_frames()  # (2.6.0)
        if region == "lag3":
            return md_lag3()  # (2.6.0)
        return md(region)
    cheat = region == "cheat"
    data = {"md": mega, "gen": mega, "bin": mega, "sms": lambda: sms(cheat), "gg": lambda: gg(cheat),
            "32x": lambda: s32x(fm=region in ("fm", "fmpwm"), pwm=region == "fmpwm")}[ext]()
    with open(out, "wb") as f:
        f.write(data)
    print(f"wrote {out} ({ext}, {region}, {len(data)} bytes)")


if __name__ == "__main__":
    main()
