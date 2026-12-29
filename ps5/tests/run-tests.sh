#!/bin/bash
# Genesis Plus GX PS5 host tests: the real port code (main-boot, shims, frontend, Genesis Plus GX's core; the installer and the
# helper) on Linux, with the PS5 calls faked by host/sce_host.cpp. A scripted pad drives the app; flips are
# de-tiled to PPM and checked. Each system gets a tiny test ROM (tests/make_test_rom.py): red backdrop, green
# while Cross is held.
set -u
cd "$(dirname "$0")/.."
BIN=$PWD/build/host/genplus-ps5-host
INSTALLER=$PWD/build/host/genplus-ps5-installer
HELPER=$PWD/build/host/genplus-ps5-helper
# ports nobody listens on, so the app's ordinary runs find no helper and no ELF loader
export GENPLUS_HELPER_PORT=$((20000 + RANDOM % 10000)) GENPLUS_ELFLDR_PORT=$((30000 + RANDOM % 10000)) GENPLUS_JB_NO_OTHERS=1
# the debug logs are off by default (2.0): the tests read boot.log, so here a settings file without the key means on
export GENPLUS_LOGS_DEFAULT=1
CHECK="python3 $PWD/tests/check_ppm.py"
RECT="python3 $PWD/tests/check_rect.py"
ROM="python3 $PWD/tests/make_test_rom.py"
WORK=${WORK:-$(mktemp -d)}
ONLY=${ONLY:-}
PASS=0
FAIL=0

# pad bits
CROSS=4000; CIRCLE=2000; TRIANGLE=1000; UP=10; DOWN=40; RIGHT=20; L2=100; R2=200; L3R3=6; OPTIONS=8
L2UP=$(printf %x $((0x$L2 | 0x$UP))); L2DOWN=$(printf %x $((0x$L2 | 0x$DOWN))); L2R2=$(printf %x $((0x$L2 | 0x$R2)))
# pause menu: L3+R3, then Up from "Resume" wraps to "Quit Genesis Plus GX PS5"
# the shelf: Options, then Cross on "Quit"
SHELFQUIT_AT() { echo "$1:$OPTIONS;$(($1 + 2)):0;$(($1 + 10)):$CROSS;$(($1 + 12)):0"; }
QUITAT() { echo "$1:$L3R3;$(($1 + 2)):0;$(($1 + 10)):$UP;$(($1 + 12)):0;$(($1 + 20)):$CROSS;$(($1 + 22)):0"; }

ok() { echo "  ok: $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $*"; FAIL=$((FAIL + 1)); }
expect() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
want() { [ -z "$ONLY" ] || [[ " $ONLY " == *" $1 "* ]]; }

newroot() {
	local t=$WORK/$1
	rm -rf "$t" && mkdir -p "$t/root/roms" "$t/dump"
	echo "shader=0" >"$t/root/genplus-ps5.ini" # the plain picture: the colour checks expect it (group 21 tests the shaders)
	echo "$t"
}

run() { # dir pad dumps [args...]
	local t=$1 pad=$2 dumps=$3
	shift 3
	GENPLUS_HOST_OFFLINE=${OFFLINE-1} GENPLUS_COVER_URL=${COVER_URL-} \
	GENPLUS_PS5_ROOT=$t/root GENPLUS_PS5_HOMEBREW=$t/homebrew GENPLUS_HOST_DUMP_DIR=$t/dump GENPLUS_HOST_DUMP=$dumps \
		GENPLUS_HOST_MAX_FLIPS=${MAXFLIPS-5000} GENPLUS_HOST_PAD=$pad ASAN_OPTIONS=detect_leaks=0 timeout 180 "$BIN" "$@" >"$t/out.txt" 2>&1
	echo $?
}
nosan() { expect "! grep -q 'runtime error\|AddressSanitizer' $1/out.txt" "no sanitizer reports"; }
# The middle card's placeholder (2.2.1): where the SNES pad's four coloured dots were (2.2 and before) none of them;
# a Mega Drive card has three dark buttons in a row (the middle one at 1234,226), a Master System / Game Gear /
# SG-1000 card two (1203,226 and 1266,226) and nothing between them.
PH_DARK="34 34 40 16"
no_snes_dots() { # ppm
	local p c
	for p in "1203 226" "1240 194" "1276 226" "1240 258"; do
		for c in "225 60 70" "240 200 60" "70 180 90" "70 110 230"; do
			$CHECK "$1" $p $c 40 >/dev/null 2>&1 && return 1
		done
	done
	return 0
}
md_emblem() { $CHECK "$1" 1234 226 $PH_DARK >/dev/null && ! $CHECK "$1" 1203 226 $PH_DARK >/dev/null 2>&1; }
sms_emblem() { $CHECK "$1" 1203 226 $PH_DARK >/dev/null && $CHECK "$1" 1266 226 $PH_DARK >/dev/null && ! $CHECK "$1" 1234 226 $PH_DARK >/dev/null 2>&1; }

# A game for each system: picture where the log says, Cross -> green, quit from the pause menu.
system_test() { # name ext label
	local name=$1 ext=$2 label=$3
	local T
	T=$(newroot "$name")
	$ROM "$T/root/roms/test.$ext" ${4:-ntsc} >/dev/null
	local rc
	rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "90,130" "$T/root/roms/test.$ext")
	expect "[ $rc = 0 ]" "$label: exit code 0 (got $rc)"
	expect "grep -q 'running \"test\" ($label)' $T/root/logs/boot.log" "$label: Genesis Plus GX runs it"
	expect "$RECT $T/dump/flip00090.ppm $T/root/logs/boot.log red >/dev/null" "$label: red picture where the log says, black around it"
	expect "$CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null" "$label: Cross -> green"
	nosan "$T"
}

if want 1; then
echo "== 1. Mega Drive from the command line: picture, input, quick save (L2 + Up), quit from the pause menu"
T=$(newroot t1)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$CROSS;140:0;200:$L2UP;205:0;$(QUITAT 220)" "90,130" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "$RECT $T/dump/flip00090.ppm $T/root/logs/boot.log red >/dev/null" "red picture where the log says, black around it"
expect "$CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null" "the Mega Drive backdrop is red"
expect "$CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null" "Cross -> Mega Drive B -> green"
expect "[ -f $T/root/states/MegaDrive/test.state1 ]" "L2 + Up wrote states/MegaDrive/test.state1"
expect "grep -q 'running \"test\" (Mega Drive), 59.9' $T/root/logs/boot.log" "a 60 Hz Mega Drive game"
expect "grep -q 'save state 1: ok' $T/root/logs/boot.log" "logged the save"
expect "grep -q 'Fit to screen' $T/root/logs/boot.log" "fit to screen by default"
expect "grep -q '\[core\] ' $T/root/logs/boot.log" "the core's own log reaches boot.log"
nosan "$T"
fi

if want 2; then
echo "== 2. the other systems"
system_test t2sms sms "Master System"
system_test t2gg gg "Game Gear"
system_test t2gen gen "Mega Drive"
fi

if want 3; then
echo "== 3. shelf -> game -> back to the shelf -> quit"
T=$(newroot t3)
$ROM "$T/root/roms/Test Game (USA).md" ntsc >/dev/null
mkdir -p "$T/root/roms/Action"
rc=$(run "$T" "0:0;40:$CROSS;42:0;150:$L3R3;152:0;160:$UP;162:0;164:$UP;166:0;170:$CROSS;172:0;200:$OPTIONS;202:0;210:$CROSS;212:0" "20,35,120,190")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "[ -f $T/dump/flip00020.ppm ]" "the shelf was shown"
expect "$CHECK $T/dump/flip00120.ppm 960 540 red >/dev/null" "the game picked on the shelf runs"
expect "grep -q 'last_rom=.*Test Game (USA).md' $T/root/genplus-ps5.ini" "the shelf remembers the last game"
expect "grep -q 'game closed' $T/root/logs/boot.log" "back to the list closed the game"
nosan "$T"
fi

if want 4; then
echo "== 4. a 50 Hz (PAL) game runs at 50 frames a second"
T=$(newroot t4)
$ROM "$T/root/roms/pal.md" pal >/dev/null
start=$(date +%s.%N)
rc=$(run "$T" "0:0;$(QUITAT 300)" "" "$T/root/roms/pal.md")
end=$(date +%s.%N)
secs=$(python3 -c "print(round($end - $start, 2))")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "python3 -c 'import sys; sys.exit(0 if 5.0 <= $secs <= 9.5 else 1)'" "300 frames took ${secs}s (~6 s at 50 fps)"
expect "grep -q 'running \"pal\" (Mega Drive), 49.[0-9]' $T/root/logs/boot.log" "the core runs the European game at 50 Hz"
fi

if want 5; then
echo "== 5. Sega CD without its BIOS: the screen names the files; the tracks of a .cue are not games of their own"
T=$(newroot t5)
mkdir -p "$T/root/roms/SegaCD" "$T/root/roms/MegaDrive"
head -c $((2352 * 300)) /dev/zero >"$T/root/roms/SegaCD/Game (USA) (Track 1).bin"
head -c $((2352 * 100)) /dev/zero >"$T/root/roms/SegaCD/Game (USA) (Track 2).bin"
cat >"$T/root/roms/SegaCD/Game (USA).cue" <<'CUE'
FILE "Game (USA) (Track 1).bin" BINARY
  TRACK 01 MODE1/2352
    INDEX 01 00:00:00
FILE "Game (USA) (Track 2).bin" BINARY
  TRACK 02 AUDIO
    INDEX 00 00:00:00
    INDEX 01 00:02:00
CUE
$ROM "$T/root/roms/MegaDrive/Alpha (USA).md" ntsc >/dev/null
# the shelf: Alpha, then Game; Right -> Game, Cross -> the BIOS message, Cross -> back, Options -> quit
rc=$(run "$T" "0:0;30:$RIGHT;32:0;50:$CROSS;52:0;90:$CROSS;92:0;110:$OPTIONS;112:0;120:$CROSS;122:0" "70")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q '\[games\] 2 ROM(s)' $T/root/logs/boot.log" "the shelf lists the .cue and the .md, not the tracks"
expect "grep -q 'missing firmware: Sega CD BIOS' $T/root/logs/boot.log" "logged: the Sega CD BIOS is missing"
expect "grep -q 'could not start .*Game (USA).cue: missing the Sega CD BIOS' $T/root/logs/boot.log" "the game wasn't started"
expect "[ -f $T/dump/flip00070.ppm ]" "a message was on the screen"
mkdir -p "$T/root/bios" && head -c 131072 /dev/zero >"$T/root/bios/bios_CD_U.bin"
rc=$(GENPLUS_HOST_QUIT_AFTER=3 run "$T" "0:0" "" "$T/root/roms/SegaCD/Game (USA).cue")
expect "grep -q 'loading .*Game (USA).cue' $T/root/logs/boot.log && ! grep -q 'missing firmware' $T/root/logs/boot.log" "with bios/bios_CD_U.bin the disc goes to the core"
nosan "$T"
fi

if want 6; then
echo "== 6. integer scale and scanlines from the settings file; load state with L2 + Down"
T=$(newroot t6)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
printf 'scale=1\nscanlines=1\n' >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;60:$L2UP;62:0;80:$L2DOWN;82:0;$(QUITAT 100)" "50" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'Integer scale, scanlines' $T/root/logs/boot.log" "integer scale with scanlines"
expect "$RECT $T/dump/flip00050.ppm $T/root/logs/boot.log red >/dev/null" "red picture where the log says"
expect "python3 - $T/dump/flip00050.ppm <<'PY'
import sys
d = open(sys.argv[1], 'rb').read().split(b'\n', 3)
w, h = map(int, d[1].split()); px = d[3]
reds = {px[(y * w + 960) * 3] for y in range(100, 980)}
top = max(reds)
sys.exit(0 if top >= 200 and any(0.35 * top <= r <= 0.65 * top for r in reds) else 1)
PY" "scanline rows are darker"
expect "grep -q 'load state 1: ok' $T/root/logs/boot.log" "L2 + Down loaded the state"
nosan "$T"
fi

if want 7; then
echo "== 7. a zipped game; the sound stays fed and near the 60 ms target"
T=$(newroot t7)
$ROM "$T/game.md" ntsc >/dev/null
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w',zipfile.ZIP_DEFLATED); z.write(sys.argv[2],'game.md'); z.close()" "$T/root/roms/game.zip" "$T/game.md"
rc=$(GENPLUS_HOST_REALTIME=1 run "$T" "0:0;$(QUITAT 760)" "100" "$T/root/roms/game.zip")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'loading .*game.zip -> game.md' $T/root/logs/boot.log" "the game inside the zip is loaded"
expect "$CHECK $T/dump/flip00100.ppm 960 540 red >/dev/null" "the zipped game runs"
u2=$(grep -o 'audio queued .*underruns [0-9]*' "$T/root/logs/boot.log" | sed -n 2p | grep -o '[0-9]*$')
u3=$(grep -o 'audio queued .*underruns [0-9]*' "$T/root/logs/boot.log" | sed -n 3p | grep -o '[0-9]*$')
lat=$(grep -o 'audio queued [0-9]* ([0-9]* ms' "$T/root/logs/boot.log" | sed -n 3p | grep -o '([0-9]*' | tr -d '(')
under=$(( ${u3:-999} - ${u2:-0} ))
expect "[ $under -le 2 ]" "audio underruns over 5 s of play: $under"
# the floor is low: a slow test machine (ASan, 2 cores) runs a little under 60 fps and drains the ring toward it
expect "[ ${lat:-0} -ge 15 ] && [ ${lat:-0} -le 120 ]" "audio latency ${lat:-?} ms"
nosan "$T"
fi

if want 8; then
echo "== 8. little video memory: 720p scan-out; memory busy at first: retries"
T=$(newroot t8)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_DIRECT_MAX_MIB=12 run "$T" "0:0;$(QUITAT 100)" "90" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'scan-out 1280x720' $T/root/logs/boot.log" "fell back to 1280x720"
expect "head -2 $T/dump/flip00090.ppm | grep -q '1280 720'" "the flips are 1280x720"
expect "$RECT $T/dump/flip00090.ppm $T/root/logs/boot.log red >/dev/null" "game picture in place (720p)"
T=$(newroot t8b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_DIRECT_FAIL_FIRST=9 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'retrying (1)' $T/root/logs/boot.log && grep -q 'scan-out 1920x1080' $T/root/logs/boot.log" "retried, then got 1080p"
fi

if want 9; then
echo "== 9. GenesisPlusGXPS5.elf installs the app (icon and libc.prx included), stays as the helper, repairs"
T=$(newroot t9)
APP=$T/homebrew/PPSA99921
inst() { # dir -> runs the installer; it stays running as the helper when the port is free
	GENPLUS_PS5_ROOT=$1/root GENPLUS_PS5_HOMEBREW=$1/homebrew GENPLUS_PS5_APPMETA=$1/appmeta ASAN_OPTIONS=detect_leaks=0 timeout 60 "$INSTALLER" >>"$1/inst.txt" 2>&1
}
waitfor() { for i in $(seq 1 50); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
stop_helpers() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; pkill -f 'received.elf' 2>/dev/null; sleep 0.3; }
stop_helpers
inst "$T" &
expect "waitfor $T/root/logs/installer.log 'listening on 127.0.0.1'" "the installer stays running as the helper"
expect "cmp -s $APP/sce_sys/icon0.png app/sce_sys/icon0.png" "icon0.png installed (the Genesis Plus GX PS5 icon)"
expect "cmp -s $APP/sce_sys/pic0.dds app/sce_sys/pic0.dds && cmp -s $APP/sce_sys/pic1.dds app/sce_sys/pic1.dds && cmp -s $APP/sce_sys/param.json app/sce_sys/param.json" "pic0.dds/pic1.dds (background) and param.json installed"
expect "cmp -s $APP/eboot.bin tests/fake-eboot.bin" "eboot.bin installed"
expect "cmp -s $APP/sce_module/libc.prx tests/fake-libc.prx" "sce_module/libc.prx installed"
expect "grep -q 'Genesis Plus GX PS5 [0-9.]* installed. Open it from the Genesis Plus GX PS5 icon' $T/inst.txt" "install notification says to open the icon"
expect "! ls $APP/*.part $APP/sce_sys/*.part $APP/sce_module/*.part 2>/dev/null | grep -q ." "no .part files left"
inst "$T"
expect "grep -q 'is up to date' $T/root/logs/installer.log && ! grep -q 'wrote' $T/root/logs/installer.log" "sent again: nothing rewritten"
expect "grep -q 'a helper is already running' $T/root/logs/installer.log" "sent again: the second copy leaves the helper to the first"
echo broken > $APP/sce_sys/icon0.png
inst "$T"
expect "cmp -s $APP/sce_sys/icon0.png app/sce_sys/icon0.png" "a damaged icon is put back"
META=$T/appmeta/PPSA99921
mkdir -p "$META" && echo old > "$META/pic0.png" && echo old > "$META/icon0.png" && cp app/sce_sys/param.json "$META/"
echo old > "$APP/sce_sys/pic0.png"
inst "$T"
expect "cmp -s $META/pic0.dds app/sce_sys/pic0.dds && cmp -s $META/pic1.dds app/sce_sys/pic1.dds && cmp -s $META/icon0.png app/sce_sys/icon0.png" "appmeta gets the background (pic0/pic1.dds) and icon"
expect "[ ! -f $META/pic0.png ] && [ ! -f $APP/sce_sys/pic0.png ]" "an old pic0.png is removed"
expect "grep -q 'Home screen art updated' $T/inst.txt" "the notification says the home screen art changed"
stop_helpers
expect "[ \$(find $T -path '*PPSA9992[234]*' -o -path '*PPSA9900[0-9]*' -o -path '*PPSA9901[0-9]*' -o -path '*PPSA99203*' | wc -l) = 0 ]" "nothing written for the other ports (PPSA99922-24, their old PPSA99009-12) or PS5SX2 (PPSA99203)"
fi

if want 10; then
echo "== 10. covers per system: download, git-symlink, name by CRC, your own cover first, 404 remembered"
T=$(newroot t10)
MDREPO=Sega_-_Mega_Drive_-_Genesis; SMSREPO=Sega_-_Master_System_-_Mark_III
mkdir -p "$T/srv/$MDREPO/Named_Boxarts" "$T/srv/$SMSREPO/Named_Boxarts" "$T/root/covers/MegaDrive" "$T/root/roms/MegaDrive" "$T/root/roms/MasterSystem"
python3 - "$T/srv" "$T/root/covers" "$MDREPO" "$SMSREPO" <<'PY'
import sys
from PIL import Image
srv, covers, md, sms = sys.argv[1:5]
m, s = f"{srv}/{md}/Named_Boxarts", f"{srv}/{sms}/Named_Boxarts"
Image.new('RGB', (512, 357), (255, 0, 0)).save(m + '/Sonic The Hedgehog (USA, Europe).png')
Image.new('RGB', (512, 357), (0, 255, 0)).save(m + '/Streets of Rage 2 (Europe).png')
open(m + '/Streets of Rage 2 (USA).png', 'w').write('Streets of Rage 2 (Europe).png')
Image.new('RGB', (512, 357), (255, 255, 0)).save(m + '/Golden Axe (World).png')
Image.new('RGB', (360, 512), (0, 0, 255)).save(covers + '/MegaDrive/Golden Axe (World).png')
Image.new('RGB', (360, 512), (255, 0, 255)).save(s + '/Alex Kidd in Miracle World (USA, Europe).png')
PY
for n in "Sonic The Hedgehog (USA, Europe)" "Comix Zone (USA)" "Golden Axe (World)"; do $ROM "$T/root/roms/MegaDrive/$n.md" ntsc >/dev/null; done
$ROM "$T/root/roms/MasterSystem/Alex Kidd in Miracle World (USA, Europe).sms" >/dev/null
$ROM "$T/root/roms/MegaDrive/sor2.md" ntsc >/dev/null
python3 tests/forge_crc.py "$T/root/roms/MegaDrive/sor2.md" $(grep -P "^md\t[0-9A-F]{8}\tStreets of Rage 2 \(USA\)$" frontend/data/nointro.tsv | cut -f2) >/dev/null
PORT=18080
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
sleep 1
# shelf order: Alex Kidd, Comix Zone, Golden Axe, Sonic The Hedgehog, Streets of Rage 2
rc=$(OFFLINE= COVER_URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png" GENPLUS_HOST_REALTIME=1 run "$T" \
	"0:0;180:$RIGHT;182:0;230:$RIGHT;232:0;280:$RIGHT;282:0;330:$RIGHT;332:0;380:$OPTIONS;382:0;390:$CROSS;392:0" "170,220,270,320,370")
kill $SRVPID 2>/dev/null
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'sor2.md \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log" "sor2.md named by its CRC"
expect "[ -f '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' ]" "a Mega Drive cover saved in covers/MegaDrive"
expect "[ -f '$T/root/covers/MasterSystem/Alex Kidd in Miracle World (USA, Europe).png' ]" "a Master System cover from its repository, in covers/MasterSystem"
expect "[ -f '$T/root/covers/MegaDrive/Comix Zone (USA).missing' ]" "a 404 is remembered (.missing)"
expect "grep -q 'is a link to Streets of Rage 2 (Europe).png' $T/root/logs/boot.log" "a git-symlink cover is followed"
expect "! grep -q 'GET .*Golden%20Axe' $T/root/logs/boot.log" "your own cover (covers/MegaDrive/<ROM name>.png): nothing downloaded for it"
expect "$CHECK $T/dump/flip00170.ppm 960 420 255 0 255 >/dev/null" "Alex Kidd shows the Master System (magenta) cover"
expect "! $CHECK $T/dump/flip00220.ppm 960 420 255 0 0 >/dev/null 2>&1 && ! $CHECK $T/dump/flip00220.ppm 960 420 0 255 0 >/dev/null 2>&1" "no cover online: a placeholder card"
expect "no_snes_dots $T/dump/flip00220.ppm && md_emblem $T/dump/flip00220.ppm" "the placeholder shows a Mega Drive pad's three buttons, not the SNES pad's coloured dots"
expect "$CHECK $T/dump/flip00270.ppm 960 420 0 0 255 >/dev/null" "Golden Axe shows your own (blue) cover, not the server's"
expect "$CHECK $T/dump/flip00320.ppm 960 420 255 0 0 >/dev/null" "Sonic shows the downloaded (red) cover"
expect "$CHECK $T/dump/flip00370.ppm 960 420 0 255 0 >/dev/null" "Streets of Rage 2 shows the linked (green) cover"
nosan "$T"
fi

if want 11; then
echo "== 11. offline: no download is tried, the shelf still works"
T=$(newroot t11)
$ROM "$T/root/roms/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
rc=$(run "$T" "0:0;30:$OPTIONS;32:0;40:$CROSS;42:0" "20")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'not connected' $T/root/logs/boot.log && ! grep -q 'GET ' $T/root/logs/boot.log" "no request made without a network"
fi

if want 12; then
echo "== 12. the shelf's tabs: Down shows one system; the game picked there runs"
T=$(newroot t12)
$ROM "$T/root/roms/Alpha (USA).sms" >/dev/null
$ROM "$T/root/roms/Beta (USA).md" ntsc >/dev/null
$ROM "$T/root/roms/Gamma (USA).gg" >/dev/null
rc=$(run "$T" "0:0;30:$DOWN;32:0;60:$CROSS;62:0;$(QUITAT 160)" "25,55,150")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q '\[shelf\] tab Mega Drive: 1 game(s)' $T/root/logs/boot.log" "Down: the Mega Drive tab, one game"
expect "grep -q 'loading .*Beta (USA).md' $T/root/logs/boot.log" "the Mega Drive game was started from its tab"
expect "grep -q 'shelf_family=1' $T/root/genplus-ps5.ini" "the tab is remembered"
expect "no_snes_dots $T/dump/flip00025.ppm && sms_emblem $T/dump/flip00025.ppm" "a Master System game's placeholder: two buttons (1 2), not the SNES pad's dots"
expect "no_snes_dots $T/dump/flip00055.ppm && md_emblem $T/dump/flip00055.ppm" "a Mega Drive game's placeholder: three buttons (A B C)"
expect "$CHECK $T/dump/flip00150.ppm 960 540 red >/dev/null" "the Mega Drive game runs"
nosan "$T"
fi

if want 13; then
echo "== 13. settings from the shelf (Triangle); fast forward (R2) and rewind (L2 + R2); the pause menu saves a state"
T=$(newroot t13)
$ROM "$T/root/roms/Alpha (USA).md" ntsc >/dev/null
# Triangle -> settings ("Shader" first, Down -> "Screen size"), Right -> integer scale, Circle -> back; Cross -> play
rc=$(GENPLUS_HOST_REALTIME=1 run "$T" "0:0;30:$TRIANGLE;32:0;36:$DOWN;38:0;40:$RIGHT;42:0;50:$CIRCLE;52:0;70:$CROSS;72:0;150:$R2;250:0;300:$L2R2;340:0;360:$L3R3;362:0;370:$DOWN;372:0;380:$CROSS;382:0;400:$CIRCLE;402:0;$(QUITAT 440)" "45")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'scale=1' $T/root/genplus-ps5.ini" "the settings screen changed the screen size"
expect "grep -q 'fast forward on' $T/root/logs/boot.log && grep -q 'fast forward off' $T/root/logs/boot.log" "R2 held: fast forward"
expect "grep -q 'rewind on' $T/root/logs/boot.log && grep -q 'rewind off' $T/root/logs/boot.log" "L2 + R2 held: rewind"
expect "[ -f '$T/root/states/MegaDrive/Alpha (USA).state1' ]" "the pause menu's Save state wrote slot 1"
nosan "$T"
fi

if want 14; then
echo "== 14. the pad is shared with the system (handle 0x809b0081, as on the console)"
T=$(newroot t14)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_PAD_SHARED=1 GENPLUS_HOST_REALTIME=1 run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 300)" "130" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'using 809b0081 (shared with the system)' $T/root/logs/boot.log" "the system's handle is used"
expect "[ \$(grep -c 'scePadOpen' $T/root/logs/boot.log) = 1 ]" "opened once, not every 2 seconds"
expect "$CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null" "its buttons reach the game (Cross -> green)"
fi

if want 15; then
echo "== 15. the app asks the helper to let it out of the sandbox"
waitfor() { for i in $(seq 1 50); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
stop_helpers() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; pkill -f 'received.elf' 2>/dev/null; sleep 0.3; }
T=$(newroot t15)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
QUIT=$(QUITAT 30)
GENPLUS_PS5_ROOT=$T/hroot ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/hroot/logs/helper.log" "listening" || sleep 1
rc=$(run "$T" "$QUIT" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'Genesis Plus GX helper (port [0-9]*): ret 0' $T/root/logs/boot.log" "the helper said yes"
expect "grep -q 'jailbreak: Genesis Plus GX helper' $T/root/logs/boot.log" "logged before /data was open, written to boot.log"
expect "grep -q 'letting it out' $T/hroot/logs/helper.log" "the helper let the app's process out"
stop_helpers
T=$(newroot t15b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
GENPLUS_HOST_JB_TITLE=PPSA99009 GENPLUS_PS5_ROOT=$T/hroot ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/hroot/logs/helper.log" "listening" || sleep 1
rc=$(run "$T" "$QUIT" "" "$T/root/roms/test.md")
expect "grep -q 'title PPSA99009 is not Genesis Plus GX PS5' $T/hroot/logs/helper.log" "the helper lets out no other title (not even Snes9x PS5)"
stop_helpers

echo "== 16. no helper running: the app hands its own helper to the ELF loader, then asks it"
T=$(newroot t16)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
python3 - "$GENPLUS_ELFLDR_PORT" "$T" <<'PY' &
import os, socket, subprocess, sys
port, t = int(sys.argv[1]), sys.argv[2]
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', port)); s.listen(1); s.settimeout(60)
c, _ = s.accept()
data = b''
while True:
    d = c.recv(65536)
    if not d: break
    data += d
path = t + '/received.elf'
open(path, 'wb').write(data); os.chmod(path, 0o755)
env = dict(os.environ, GENPLUS_PS5_ROOT=t + '/hroot', ASAN_OPTIONS='detect_leaks=0')
p = subprocess.Popen(['timeout', '30', path], env=env, stdout=open(t + '/helper.txt', 'w'), stderr=subprocess.STDOUT)
open(t + '/helper.pid', 'w').write(str(p.pid))
PY
LPID=$!
sleep 0.5
rc=$(run "$T" "$QUIT" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "cmp -s $T/received.elf $HELPER" "the ELF loader got the helper built into the app"
expect "grep -q 'jailbreak: Genesis Plus GX helper (started by the app)' $T/root/logs/boot.log" "then the helper it started let it out"
wait $LPID 2>/dev/null
stop_helpers
fi

if want 17; then
echo "== 17. no /data even so: the screen says what to do; the screen busy at first: retries"
T=$(newroot t17)
rm -rf "$T/root" && echo "not a folder" >"$T/root" # the app can't create its folders there
rc=$(run "$T" "0:0;30:$CROSS;32:0" "20")
expect "[ $rc = 2 ]" "exit code 2 (got $rc)"
expect "grep -q 'no access to /data' $T/out.txt" "logged: no access to /data"
expect "[ -f $T/dump/flip00020.ppm ]" "a message was on the screen"
T=$(newroot t17b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_VIDEO_BUSY=3 run "$T" "$(QUITAT 30)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "[ \$(grep -c 'sceVideoOutOpen -> .*80290009' $T/root/logs/boot.log) = 3 ] && grep -q 'scan-out 1920x1080' $T/root/logs/boot.log" "VideoOut busy three times, then opened"
expect "grep -q 'splash screen hidden' $T/root/logs/boot.log" "the splash screen is hidden"
fi

if want 18; then
echo "== 18. covers in the background: the helper downloads them while the shelf runs; an older helper: the prefetch"
waitfor() { for i in $(seq 1 50); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
stop_helpers() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; pkill -f 'received.elf' 2>/dev/null; sleep 0.3; }
stop_helpers
T=$(newroot t18)
SRV=$T/srv/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts; mkdir -p "$SRV" "$T/root/covers"
COVER="Sonic The Hedgehog (USA, Europe).png"
python3 -c "from PIL import Image; Image.new('RGB',(512,357),(255,0,0)).save('$SRV/$COVER')"
$ROM "$T/root/roms/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
PORT=18081
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
GENPLUS_PS5_ROOT=$T/root ASAN_OPTIONS=detect_leaks=0 timeout 120 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/root/logs/helper.log" "listening" || sleep 1
URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png"
rc=$(OFFLINE= COVER_URL="$URL" GENPLUS_HOST_REALTIME=1 run "$T" "0:0;300:$OPTIONS;302:0;310:$CROSS;312:0" "20,280")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'the helper downloads the covers while the app runs: nothing to wait for' $T/root/logs/boot.log && ! grep -q 'restarting' $T/root/logs/boot*.log" "the app starts at once: no download before /data, no restart"
expect "grep -q 'MegaDrive/Sonic The Hedgehog (USA, Europe).png' $T/root/covers/wanted.txt" "the missing cover goes to covers/wanted.txt"
expect "grep -q 'MegaDrive/Sonic The Hedgehog (USA, Europe).png -> 200' $T/root/logs/helper.log && cmp -s '$T/root/covers/MegaDrive/$COVER' '$SRV/$COVER'" "the helper downloaded it into covers/MegaDrive"
expect "! $CHECK $T/dump/flip00020.ppm 960 420 255 0 0 >/dev/null 2>&1 && $CHECK $T/dump/flip00280.ppm 960 420 255 0 0 >/dev/null" "the shelf showed its card, then the cover once it landed"
expect "grep -q '^0 1 idle' $T/root/covers/progress.txt" "covers/progress.txt: nothing left, 1 fetched"
kill $SRVPID 2>/dev/null
stop_helpers
# an older helper (1.4's protocol: the list without "covers: background"): the prefetch before /data, as before
T=$(newroot t18b)
mkdir -p "$T/srv/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts" "$T/root/covers"
cp "$SRV/$COVER" "$T/srv/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts/"
$ROM "$T/root/roms/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
printf 'MegaDrive/%s\thttp://127.0.0.1:%s/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts/Sonic%%20The%%20Hedgehog%%20%%28USA%%2C%%20Europe%%29.png\n' "$COVER" $PORT >"$T/wanted.txt"
python3 - "$GENPLUS_HELPER_PORT" "$T/wanted.txt" <<'PY' &
import socket, struct, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', int(sys.argv[1]))); s.listen(4); s.settimeout(60)
text = open(sys.argv[2], 'rb').read()
end = time.time() + 60
while time.time() < end:
    try:
        c, _ = s.accept()
    except OSError:
        break
    req = b''
    while len(req) < 0xA10:
        d = c.recv(0xA10 - len(req))
        if not d: break
        req += d
    if len(req) == 0xA10:
        magic, cmd, pid, ret = struct.unpack_from('<IiiI', req, 0)
        out = bytearray(req)
        if cmd == 6:
            struct.pack_into('<i', out, 12, len(text)); c.sendall(bytes(out) + text)
        elif cmd == 5:
            struct.pack_into('<i', out, 12, 0); out[16:18] = b'ok'; c.sendall(bytes(out))
    c.close()
PY
OLDPID=$!
sleep 0.5
rc=$(OFFLINE= COVER_URL="$URL" run "$T" "0:0;30:$OPTIONS;32:0;40:$CROSS;42:0" "")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q '\[prefetch\] 1 of 1 fetched' $T/root/logs/boot.log && cmp -s '$T/root/covers/MegaDrive/$COVER' '$SRV/$COVER'" "an older helper: the cover is prefetched before /data and saved"
kill $OLDPID $SRVPID 2>/dev/null
stop_helpers
fi

if want 19; then
echo "== 19. the system folders: made in roms/ and covers/ at start; covers cached by older builds are moved"
T=$(newroot t19)
mkdir -p "$T/root/covers"
$ROM "$T/root/roms/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
python3 -c "from PIL import Image; Image.new('RGB',(512,357),(0,0,255)).save('$T/root/covers/md - Sonic The Hedgehog (USA, Europe).png')"
echo x >"$T/root/covers/gg - Some Game (USA).missing"
rc=$(run "$T" "0:0;60:$OPTIONS;62:0;70:$CROSS;72:0" "50")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
for d in MegaDrive SegaCD MasterSystem GameGear SG1000 32X; do
	expect "[ -d $T/root/roms/$d ] && [ -d $T/root/covers/$d ]" "roms/$d and covers/$d made"
done
expect "[ -f '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' ] && [ ! -f '$T/root/covers/md - Sonic The Hedgehog (USA, Europe).png' ]" "an old 'md - ' cover moved to covers/MegaDrive"
expect "[ -f '$T/root/covers/GameGear/Some Game (USA).missing' ]" "an old .missing marker moved too"
expect "$CHECK $T/dump/flip00050.ppm 960 420 0 0 255 >/dev/null" "the moved cover is on the shelf"
expect "grep -q 'moved 2 cached cover file(s)' $T/root/logs/boot.log" "logged the move"
nosan "$T"
fi

if want 20; then
echo "== 20. controls: pad type and 4-player adapter, the button layout (Settings, CONTROLS)"
T=$(newroot t20)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
# B moved from Cross to Triangle: Cross does nothing, Triangle is B (green)
printf 'btn_b=3\npad_type=2\n' >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;100:$CROSS;140:0;160:$TRIANGLE;200:0;$(QUITAT 220)" "130,190" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "$CHECK $T/dump/flip00130.ppm 960 540 red >/dev/null" "B on Triangle: Cross no longer presses B"
expect "$CHECK $T/dump/flip00190.ppm 960 540 green >/dev/null" "B on Triangle: Triangle presses B"
expect "grep -q 'controllers: 6 buttons pad' $T/root/logs/boot.log" "pad_type=2: a 6-button pad"
T=$(newroot t20b)
$ROM "$T/root/roms/test.sms" >/dev/null
printf 'pad_type=2\nmultitap=2\n' >>"$T/root/genplus-ps5.ini"
rc=$(GENPLUS_HOST_QUIT_AFTER=3 run "$T" "0:0" "" "$T/root/roms/test.sms")
expect "grep -q 'controllers: Auto (the game.s) pad$' $T/root/logs/boot.log" "a Master System game keeps its own pad"
T=$(newroot t20c)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
printf 'multitap=2\n' >>"$T/root/genplus-ps5.ini"
rc=$(GENPLUS_HOST_QUIT_AFTER=3 run "$T" "0:0" "" "$T/root/roms/test.md")
expect "grep -q 'controllers: Auto (the game.s) pad, Team Player (Sega)' $T/root/logs/boot.log" "Team Player plugged in"
T=$(newroot t20d)
$ROM "$T/root/roms/Alpha (USA).md" ntsc >/dev/null
# (1.8: the "CD add-on" row after "Sprite limit": one more Down; 2.1: the "Border" row after "Aspect ratio": one more, at 35;
# 2.6.0: the "Run-ahead" row after "Rewind": one more, at 148, the rest 6 flips later)
rc=$(run "$T" "0:0;30:$TRIANGLE;32:0;35:$DOWN;37:0;40:$DOWN;42:0;46:$DOWN;48:0;52:$DOWN;54:0;58:$DOWN;60:0;64:$DOWN;66:0;70:$DOWN;72:0;76:$DOWN;78:0;82:$DOWN;84:0;88:$DOWN;90:0;94:$DOWN;96:0;100:$DOWN;102:0;106:$DOWN;108:0;112:$DOWN;114:0;118:$DOWN;120:0;124:$DOWN;126:0;130:$DOWN;132:0;136:$DOWN;138:0;142:$DOWN;144:0;148:$DOWN;150:0;154:$RIGHT;156:0;160:$RIGHT;162:0;166:$DOWN;168:0;172:$RIGHT;174:0;178:$DOWN;180:0;184:$RIGHT;186:0;194:$CIRCLE;196:0;204:$OPTIONS;206:0;212:$CROSS;214:0" "190")
expect "[ $rc = 0 ]" "settings screen: exit code 0 (got $rc)"
expect "grep -q '^pad_type=2$' $T/root/genplus-ps5.ini && grep -q '^multitap=1$' $T/root/genplus-ps5.ini" "the settings screen set a 6-button pad and the 4 Way Play"
expect "grep -q '^btn_a=3$' $T/root/genplus-ps5.ini" "the settings screen moved A to Triangle"
nosan "$T"
fi

if want 21; then
echo "== 21. CRT shaders: CRT Easymode style by default, every shader draws, the choice is kept"
SHADERS=("Off" "CRT Easymode style" "crt-lottes" "crt-lottes-fast" "crt-1tap" "crt-2tap" "crt-hyllian-fast" "crt-nobody" "newpixie-mini" "crt-blurPi-sharp" "crt-blurPi-soft" "monoCRT")
T=$(newroot t21)
rm -f "$T/root/genplus-ps5.ini" # a first start: no settings file yet
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 160)" "90,130" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'shader CRT Easymode style' $T/root/logs/boot.log" "a first start draws the game through CRT Easymode style"
expect "python3 - $T/dump/flip00090.ppm <<'PY'
import sys
d = open(sys.argv[1], 'rb').read().split(b'\n', 3)
w, h = map(int, d[1].split()); px = d[3]
R = lambda x, y: px[(y * w + x) * 3]
col = [R(960, y) for y in range(400, 460)] # down the middle: scanlines
row = [R(x, 540) for x in range(900, 960)] # across: the aperture grille
sys.exit(0 if max(col) > 150 and min(col) < 0.85 * max(col) and len(set(row)) > 1 else 1)
PY" "scanlines and a phosphor mask on the red picture"
expect "$CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null || python3 -c \"import sys; d=open('$T/dump/flip00130.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if max(p[(y*w+960)*3+1] for y in range(520,560)) > 150 else 1)\"" "Cross -> green through the shader"
expect "grep -q 'shader [0-9.]* ms' $T/root/logs/boot.log" "the shader's drawing time is logged"
nosan "$T"
for s in $(seq 1 11); do
	T=$(newroot t21s$s)
	echo "shader=$s" >>"$T/root/genplus-ps5.ini"
	$ROM "$T/root/roms/test.md" ntsc >/dev/null
	rc=$(run "$T" "0:0;$(QUITAT 100)" "90" "$T/root/roms/test.md")
	expect "[ $rc = 0 ] && grep -q 'shader ${SHADERS[$s]})' $T/root/logs/boot.log && python3 -c \"import sys; d=open('$T/dump/flip00090.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if max(p[(y*w+960)*3] for y in range(500,580)) > 60 else 1)\"" "${SHADERS[$s]} draws the picture"
	expect "! grep -q 'runtime error\|AddressSanitizer' $T/out.txt" "${SHADERS[$s]}: no sanitizer reports"
done
T=$(newroot t21m)
$ROM "$T/root/roms/Alpha (USA).md" ntsc >/dev/null
# Triangle -> settings, the first row is Shader: Right twice -> crt-lottes-fast; Circle -> back; Options + Cross -> quit
rc=$(run "$T" "0:0;30:$TRIANGLE;32:0;40:$RIGHT;42:0;46:$RIGHT;48:0;52:$RIGHT;54:0;60:$CIRCLE;62:0;70:$OPTIONS;72:0;80:$CROSS;82:0" "50")
expect "grep -q '^shader=3$' $T/root/genplus-ps5.ini" "the settings screen's Shader row is saved (shader=0 -> 3)"
fi

if want 22; then
echo "== 22. the helper: unknown titles refused, a slow client can't block it, wanted.txt must be a plain file"
waitfor() { for i in $(seq 1 50); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
stop_helpers() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; pkill -f 'received.elf' 2>/dev/null; sleep 0.3; }
stop_helpers
T=$(newroot t22)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
# a process whose title can't be read (here: the host reports none) is not let out
GENPLUS_HOST_JB_TITLE= GENPLUS_PS5_ROOT=$T/hroot ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/hroot/logs/helper.log" "listening" || sleep 1
rc=$(run "$T" "$(QUITAT 30)" "" "$T/root/roms/test.md")
expect "grep -q 'title unknown: not Genesis Plus GX PS5' $T/hroot/logs/helper.log && ! grep -q 'letting it out' $T/hroot/logs/helper.log" "a process of unknown title is refused (fail closed)"
stop_helpers
# a client that sends one byte a second doesn't hold the helper: the app's request still goes through
T=$(newroot t22b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
GENPLUS_PS5_ROOT=$T/hroot ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/hroot/logs/helper.log" "listening" || sleep 1
python3 - "$GENPLUS_HELPER_PORT" <<'PY' &
import socket, sys, time
s = socket.create_connection(('127.0.0.1', int(sys.argv[1])))
try:
    for i in range(20):
        s.send(b'x'); time.sleep(1)
except OSError:
    pass
PY
DRIP=$!
sleep 0.5
start=$(date +%s)
rc=$(run "$T" "$(QUITAT 30)" "" "$T/root/roms/test.md")
secs=$(( $(date +%s) - start ))
expect "grep -q 'Genesis Plus GX helper (port [0-9]*): ret 0' $T/root/logs/boot.log" "with a slow client connected, the app is still let out"
expect "[ $secs -lt 15 ]" "and without waiting for the slow client (${secs}s)"
kill $DRIP 2>/dev/null
stop_helpers
# covers/wanted.txt as a symbolic link to another file: not read
T=$(newroot t22c)
mkdir -p "$T/hroot/covers"
echo "secret" >"$T/secret.txt"
ln -s "$T/secret.txt" "$T/hroot/covers/wanted.txt"
GENPLUS_PS5_ROOT=$T/hroot ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/hroot/logs/helper.log" "listening" || sleep 1
python3 - "$GENPLUS_HELPER_PORT" "$T/answer.bin" <<'PY'
import socket, struct, sys
s = socket.create_connection(('127.0.0.1', int(sys.argv[1])))
req = bytearray(0xA10)
struct.pack_into('<IiI', req, 0, 0xDEADBEEF, 6, 1234)
s.sendall(req)
data = b''
while True:
    d = s.recv(65536)
    if not d: break
    data += d
open(sys.argv[2], 'wb').write(data)
PY
expect "grep -q 'wanted-covers list, 0 bytes' $T/hroot/logs/helper.log && ! grep -q secret $T/answer.bin" "a wanted.txt that is a symbolic link is not followed"
stop_helpers
fi

if want 23; then
echo "== 23. saves: one folder per system, old saves moved, an erased battery save is written, unchanged ones aren't"
# a Mega Drive and a Master System game of the same name: each its own state
T=$(newroot t23)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
$ROM "$T/root/roms/test.sms" >/dev/null
rc=$(run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 140)" "" "$T/root/roms/test.md")
rc2=$(run "$T" "0:0;100:$L2DOWN;105:0;$(QUITAT 140)" "" "$T/root/roms/test.sms")
expect "[ $rc = 0 ] && [ $rc2 = 0 ]" "exit codes 0 (got $rc, $rc2)"
expect "[ -f $T/root/states/MegaDrive/test.state1 ] && [ ! -e $T/root/states/MasterSystem/test.state1 ]" "the Mega Drive state went to states/MegaDrive/"
expect "! grep -q 'load state 1' $T/root/logs/boot.log" "the Master System game of the same name didn't load it"
nosan "$T"
# a state of the first builds (directly in states/) is moved to the system's folder and loads
T=$(newroot t23b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 140)" "" "$T/root/roms/test.md")
mv "$T/root/states/MegaDrive/test.state1" "$T/root/states/test.state1"
rc=$(run "$T" "0:0;100:$L2DOWN;105:0;$(QUITAT 140)" "" "$T/root/roms/test.md")
expect "[ ! -e $T/root/states/test.state1 ] && [ -f $T/root/states/MegaDrive/test.state1 ]" "an old flat state was moved to states/MegaDrive/"
expect "grep -q 'load state 1: ok' $T/root/logs/boot.log" "and loads"
nosan "$T"
# battery RAM: the game writes \$42; then erases it (\$FF while B is held) -- the erase must reach the file
T=$(newroot t23c)
$ROM "$T/root/roms/save.md" sram >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/save.md")
S=$T/root/saves/MegaDrive/save.srm
expect "[ -f $S ] && python3 -c 'import sys; sys.exit(0 if 0x42 in open(\"$S\",\"rb\").read() else 1)'" "the battery save holds what the game wrote"
ino=$(stat -c %i "$S" 2>/dev/null)
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/save.md")
expect "[ \"$(stat -c %i "$S" 2>/dev/null)\" = '$ino' ]" "an unchanged battery save isn't written again"
rc=$(run "$T" "0:0;20:$CROSS;$(QUITAT 100)" "" "$T/root/roms/save.md")
expect "[ -f $S ] && python3 -c 'import sys; sys.exit(1 if 0x42 in open(\"$S\",\"rb\").read() else 0)'" "the game's erase was saved"
nosan "$T"
fi

if want 24; then
echo "== 24. audit fixes: 720p picture edges, Resume doesn't press B, odd library files, long paths, covers kept, downloads after a tab change"
SQUARE=8000
# 720p: the whole picture follows the game, its left edge included (the damage is mapped to 1280x720)
T=$(newroot t24)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_DIRECT_MAX_MIB=12 run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "130" "$T/root/roms/test.md")
expect "grep -q 'scan-out 1280x720' $T/root/logs/boot.log" "720p scan-out"
expect "$CHECK $T/dump/flip00130.ppm 180 360 green >/dev/null && $CHECK $T/dump/flip00130.ppm 1100 360 green >/dev/null" "720p: Cross turns the picture green to its edges"
nosan "$T"
# Resume with Cross: while Cross is still held the game doesn't see B (the picture stays red)
T=$(newroot t24b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$L3R3;102:0;120:$CROSS;200:0;$(QUITAT 260)" "190" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "$CHECK $T/dump/flip00190.ppm 960 540 red >/dev/null" "Cross held after Resume doesn't reach the game"
nosan "$T"
# the library: a FIFO doesn't hang the scan; an unquoted cue FILE hides its track; a zip entry with a 600-character name
T=$(newroot t24c)
mkdir -p "$T/root/roms/MegaDrive" "$T/root/roms/SegaCD/Disc"
mkfifo "$T/root/roms/MegaDrive/pipe.md"
$ROM "$T/root/roms/MegaDrive/a.md" ntsc >/dev/null
$ROM "$T/root/roms/MegaDrive/b.md" ntsc >/dev/null
printf 'FILE track01.bin BINARY\r\n  TRACK 01 MODE1/2352\r\n    INDEX 01 00:00:00\r\n' >"$T/root/roms/SegaCD/Disc/Disc.cue"
head -c 4096 /dev/zero >"$T/root/roms/SegaCD/Disc/track01.bin"
python3 - "$T/root/roms/MegaDrive/long.zip" "$T/root/roms/MegaDrive/a.md" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('x' * 600 + '.md', b'\0' * 1024)
    z.write(sys.argv[2], 'inner.md')
PY
rc=$(MAXFLIPS=400 run "$T" "0:0;30:$OPTIONS;32:0;40:$CROSS;42:0" "")
expect "[ $rc = 0 ]" "the shelf came up and quit (got $rc)"
expect "! grep -q 'pipe.md' $T/root/logs/boot.log" "a FIFO is not listed (nor read)"
expect "! grep -q 'track01.bin \[' $T/root/logs/boot.log && grep -q 'Disc.cue \[' $T/root/logs/boot.log" "FILE track01.bin (no quotes): the track is the disc's, not a game"
expect "grep -q 'long.zip \[md\]' $T/root/logs/boot.log" "a zip with a 600-character entry name still lists its game"
expect "grep -q 'MegaDrive/b.md' $T/root/covers/crc-cache.txt" "the CRC cache holds b.md"
rm -f "$T/root/roms/MegaDrive/b.md"
rc=$(MAXFLIPS=400 run "$T" "0:0;30:$OPTIONS;32:0;40:$CROSS;42:0" "")
expect "! grep -q 'MegaDrive/b.md' $T/root/covers/crc-cache.txt" "a deleted ROM leaves the CRC cache"
nosan "$T"
# a path of 255 characters or more: refused with a message, nothing overflows
T=$(newroot t24d)
D="$T/root/roms/$(printf 'd%.0s' $(seq 1 120))/$(printf 'e%.0s' $(seq 1 120))"
mkdir -p "$D"
$ROM "$D/test.md" ntsc >/dev/null
rc=$(MAXFLIPS=300 run "$T" "0:0;100:$CROSS;102:0" "" "$D/test.md")
expect "grep -q 'the path is [0-9]* characters long' $T/root/logs/boot.log" "a too-long path is refused"
nosan "$T"
# Square (fetch the cover again) while offline: the cover it has is kept
T=$(newroot t24e)
mkdir -p "$T/root/roms/MegaDrive" "$T/root/covers/MegaDrive"
$ROM "$T/root/roms/MegaDrive/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
python3 -c "from PIL import Image; Image.new('RGB',(512,357),(255,0,0)).save('$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png')"
rc=$(run "$T" "0:0;40:$SQUARE;42:0;80:$OPTIONS;82:0;90:$CROSS;92:0" "")
expect "[ -s '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' ]" "offline, Square doesn't delete the cover"
nosan "$T"
# online, Square on a ROM named as its official name (its downloaded cover is also "the cover named after the ROM"):
# the server has none (404) -> the cover stays; the server has it -> the new one replaces it
cp "$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png" "$T/old.png"
SRV=$T/srv/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts; mkdir -p "$SRV"
PORT=18094
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
sleep 1
URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png"
SQ="0:0;40:$SQUARE;42:0;200:$OPTIONS;202:0;210:$CROSS;212:0"
rc=$(OFFLINE= COVER_URL="$URL" GENPLUS_HOST_REALTIME=1 run "$T" "$SQ" "")
expect "cmp -s '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' $T/old.png && [ ! -e '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).refetch' ]" "the server has none (404): the cover stays"
python3 -c "from PIL import Image; Image.new('RGB',(512,357),(0,255,0)).save('$SRV/Sonic The Hedgehog (USA, Europe).png')"
rm -f "$T/root/covers/MegaDrive/"*.missing
rc=$(OFFLINE= COVER_URL="$URL" GENPLUS_HOST_REALTIME=1 run "$T" "$SQ" "")
kill $SRVPID 2>/dev/null
expect "cmp -s '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' '$SRV/Sonic The Hedgehog (USA, Europe).png'" "the server has it: the new cover replaces the old one"
nosan "$T"
# as on the console (a helper answers, so the shelf downloads nothing): Square puts the cover on the wanted list
# and the helper fetches it in the background (1.5; no restart); the old cover stays until the new one lands
T2=$(newroot t24g)
mkdir -p "$T2/root/roms/MegaDrive" "$T2/root/covers/MegaDrive"
$ROM "$T2/root/roms/MegaDrive/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
cp "$T/old.png" "$T2/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png"
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
GENPLUS_PS5_ROOT=$T2/root ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T2/helper.txt" 2>&1 &
for i in $(seq 1 50); do grep -q listening "$T2/root/logs/helper.log" 2>/dev/null && break; sleep 0.1; done
rc=$(OFFLINE= COVER_URL="$URL" GENPLUS_HOST_REALTIME=1 run "$T2" "0:0;40:$SQUARE;42:0;300:$OPTIONS;302:0;310:$CROSS;312:0" "")
expect "grep -q 'MegaDrive/Sonic The Hedgehog (USA, Europe).png' $T2/root/covers/wanted.txt && ! grep -q 'restarting' $T2/root/logs/boot*.log" "console: Square lists the cover for the helper, no restart"
expect "grep -q 'MegaDrive/Sonic The Hedgehog (USA, Europe).png -> 200' $T2/root/logs/helper.log && cmp -s '$T2/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' '$SRV/Sonic The Hedgehog (USA, Europe).png' && [ ! -e '$T2/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).refetch' ]" "the helper fetched the new cover over the old one"
kill $SRVPID 2>/dev/null
pkill -f "$HELPER" 2>/dev/null; sleep 0.3
# downloads still work after the shelf restarted its cover worker (another tab)
T=$(newroot t24f)
SRV=$T/srv/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts; mkdir -p "$SRV" "$T/root/roms/MegaDrive" "$T/root/roms/MasterSystem" "$T/root/covers/MasterSystem"
python3 -c "from PIL import Image; Image.new('RGB',(512,357),(255,0,0)).save('$SRV/Sonic The Hedgehog (USA, Europe).png'); Image.new('RGB',(360,512),(0,0,255)).save('$T/root/covers/MasterSystem/Alex Kidd in Miracle World (USA, Europe).png')"
$ROM "$T/root/roms/MegaDrive/Sonic The Hedgehog (USA, Europe).md" ntsc >/dev/null
$ROM "$T/root/roms/MasterSystem/Alex Kidd in Miracle World (USA, Europe).sms" >/dev/null
echo "shelf_family=3" >>"$T/root/genplus-ps5.ini"
PORT=18082
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
sleep 1
rc=$(OFFLINE= COVER_URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png" GENPLUS_HOST_REALTIME=1 run "$T" \
	"0:0;60:$DOWN;62:0;300:$OPTIONS;302:0;310:$CROSS;312:0" "")
kill $SRVPID 2>/dev/null
expect "grep -q 'tab All games' $T/root/logs/boot.log" "moved to another tab (the cover worker restarted)"
expect "cmp -s '$T/root/covers/MegaDrive/Sonic The Hedgehog (USA, Europe).png' '$SRV/Sonic The Hedgehog (USA, Europe).png'" "the new tab's cover was downloaded"
nosan "$T"
fi

if want 25; then
echo "== 25. debug logs off: nothing written (app and helper), earlier logs kept; the setting switches them at once"
# off in the ini: the game runs, no line anywhere, the previous run's boot.log untouched
T=$(newroot t25)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
echo "debug_logs=0" >>"$T/root/genplus-ps5.ini"
mkdir -p "$T/root/logs" && echo "OLD RUN" >"$T/root/logs/boot.log"
rc=$(run "$T" "0:0;$(QUITAT 100)" "90" "$T/root/roms/test.md")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "$CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null" "the game runs"
expect "[ \"\$(cat $T/root/logs/boot.log)\" = 'OLD RUN' ] && [ ! -e $T/root/logs/boot.prev.log ]" "the earlier boot.log is kept as it was, nothing new written"
expect "! grep -q '^\[genplus-ps5' $T/out.txt" "nothing on stdout either"
expect "grep -q '^debug_logs=0' $T/root/genplus-ps5.ini" "the setting stays off"
nosan "$T"
# the default (2.0): no debug_logs key and no test override -> nothing written, and the settings file says 0
T=$(newroot t25z)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_LOGS_DEFAULT= run "$T" "0:0;$(QUITAT 100)" "90" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ ! -e $T/root/logs/boot.log ] && ! grep -q '^\[genplus-ps5' $T/out.txt" "debug logs off by default: no boot.log"
expect "grep -q '^debug_logs=0' $T/root/genplus-ps5.ini && grep -q '^perf_log=0' $T/root/genplus-ps5.ini" "the default settings file has debug_logs=0 and perf_log=0"
nosan "$T"
# Settings (Triangle) -> Debug logs (Up three times from Shader: Back, Updates, then Debug logs) -> Off: that line is the last one
T=$(newroot t25b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;30:$TRIANGLE;32:0;50:$UP;52:0;60:$UP;62:0;65:$UP;67:0;70:$CROSS;72:0;90:$CIRCLE;92:0;$(SHELFQUIT_AT 120)" "")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q '^debug_logs=0' $T/root/genplus-ps5.ini" "Debug logs Off saved"
expect "tail -1 $T/root/logs/boot.log | grep -q 'debug logs turned off'" "the last line of boot.log says the logs were turned off"
nosan "$T"
# and back on: logging starts again in the same boot.log
T=$(newroot t25c)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
echo "debug_logs=0" >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;30:$TRIANGLE;32:0;50:$UP;52:0;60:$UP;62:0;65:$UP;67:0;70:$CROSS;72:0;90:$CIRCLE;92:0;$(SHELFQUIT_AT 120)" "")
expect "grep -q '^debug_logs=1' $T/root/genplus-ps5.ini" "Debug logs On saved"
expect "grep -q 'debug logs turned on' $T/root/logs/boot.log && ! grep -q 'Genesis Plus GX PS5 1\.[0-9], Genesis' $T/root/logs/boot.log" "boot.log starts at the switch (nothing from before it)"
nosan "$T"
# the helper follows the setting too
stop_helpers25() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; sleep 0.3; }
stop_helpers25
T=$(newroot t25d)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkdir -p "$T/hroot" && echo "debug_logs=0" >"$T/hroot/genplus-ps5.ini"
GENPLUS_PS5_ROOT=$T/hroot ASAN_OPTIONS=detect_leaks=0 timeout 60 "$HELPER" >"$T/helper.txt" 2>&1 &
sleep 1.5
rc=$(run "$T" "$(QUITAT 30)" "" "$T/root/roms/test.md")
expect "grep -q 'Genesis Plus GX helper (port [0-9]*): ret 0' $T/root/logs/boot.log" "the helper still lets the app out"
expect "[ ! -e $T/hroot/logs/helper.log ] && ! grep -q 'helper\]' $T/helper.txt" "with debug logs off the helper writes no log"
stop_helpers25
fi

if want 26; then
echo "== 26. the helper's own HTTPS (Mbed TLS): certificate checked, kept connection, chunks, redirects, 404"
stop_helpers26() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; sleep 0.3; }
stop_helpers26
C=$WORK/t26-certs; rm -rf "$C"; mkdir -p "$C"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$C/ca.key" -out "$C/ca.pem" -days 30 -subj "/CN=Genplus Test CA" 2>/dev/null
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$C/srv.key" -out "$C/srv.csr" -subj "/CN=localhost" 2>/dev/null
printf 'subjectAltName=DNS:localhost\nbasicConstraints=CA:FALSE\n' >"$C/ext.cnf"
openssl x509 -req -in "$C/srv.csr" -CA "$C/ca.pem" -CAkey "$C/ca.key" -CAcreateserial -out "$C/srv.pem" -days 30 -extfile "$C/ext.cnf" 2>/dev/null
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$C/other.key" -out "$C/other.pem" -days 30 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost" 2>/dev/null
SRVROOT=$WORK/t26-srv; rm -rf "$SRVROOT"; mkdir -p "$SRVROOT/Repo/Named_Boxarts"
python3 -c "
from PIL import Image
for n,c in [('A b',(255,0,0)),('B',(0,255,0)),('C',(0,0,255))]: Image.new('RGB',(512,357),c).save('$SRVROOT/Repo/Named_Boxarts/'+n+'.png')"
PORT=18443
tls_case() { # name cert key mode host -> $T with the helper's run in it
	T=$(newroot "t26-$1")
	mkdir -p "$T/root/covers"
	python3 tests/https_server.py "$SRVROOT" $PORT "$2" "$3" "$4" 2>"$T/server.txt" &
	local sp=$!
	sleep 0.6
	local u="https://$5:$PORT"
	printf 'MegaDrive/A.png\t%s/Repo/Named_Boxarts/A%%20b.png\nMegaDrive/B.png\t%s/chunked/Repo/Named_Boxarts/B.png\nMegaDrive/C.png\t%s/moved/Repo/Named_Boxarts/C.png\nMegaDrive/D.png\t%s/Repo/Named_Boxarts/D.png\n' "$u" "$u" "$u" "$u" >"$T/root/covers/wanted.txt"
	GENPLUS_EXTRA_CA=$C/ca.pem GENPLUS_PS5_ROOT=$T/root ASAN_OPTIONS=detect_leaks=0 timeout ${6:-6} "$HELPER" >"$T/helper.txt" 2>&1
	kill $sp 2>/dev/null; wait $sp 2>/dev/null
	stop_helpers26
}
tls_case good "$C/srv.pem" "$C/srv.key" keep localhost
H="$T/root/logs/helper.log"; D="$T/root/covers/MegaDrive"; S="$SRVROOT/Repo/Named_Boxarts"
expect "grep -q '\[https\] Mbed TLS 3\.6\.[0-9]*: [0-9]* CA certificate(s), + the extra CA' $H" "Mbed TLS set up with Mozilla's CA list (+ the test CA)"
expect "cmp -s '$D/A.png' '$S/A b.png'" "a cover over HTTPS (Content-Length)"
expect "cmp -s '$D/B.png' '$S/B.png'" "a chunked answer"
expect "cmp -s '$D/C.png' '$S/C.png' && grep -q 'GET /moved/' $T/server.txt" "a redirect followed"
expect "[ -f '$D/D.missing' ] && [ ! -f '$D/D.png' ]" "a 404: marked missing"
expect "[ \$(grep -c 'kept connection' $H) = 3 ]" "one connection for the four requests"
expect "! grep -q '\[http\] ' $H" "the helper doesn't use libSceHttp2"
expect "! grep -q 'runtime error\|AddressSanitizer' $T/helper.txt" "no sanitizer reports"
tls_case untrusted "$C/other.pem" "$C/other.key" keep localhost 4
H="$T/root/logs/helper.log"; D="$T/root/covers/MegaDrive"
expect "grep -q 'Certificate verification failed' $H && [ -z \"\$(ls $D 2>/dev/null)\" ]" "a certificate from an unknown CA: refused, nothing saved, nothing marked missing"
tls_case wrongname "$C/srv.pem" "$C/srv.key" keep 127.0.0.1 4
H="$T/root/logs/helper.log"; D="$T/root/covers/MegaDrive"
expect "grep -q 'Certificate verification failed' $H && [ -z \"\$(ls $D 2>/dev/null)\" ]" "a certificate for another name: refused"
tls_case closing "$C/srv.pem" "$C/srv.key" drop localhost
D="$T/root/covers/MegaDrive"
expect "[ -f '$D/A.png' ] && [ -f '$D/B.png' ] && [ -f '$D/C.png' ]" "a server that closes kept connections: a new one each time"
fi

if want 27; then
echo "== 27. the new title ID (PPSA99921): nothing under the old one (PPSA99011) is touched; our old version is named"
NEWID=PPSA99921; OLDID=PPSA99011
OURS="UP9000-${OLDID}_00-GENPLUSGXPS50001"; OTHER="UP9000-${OLDID}_00-ANOTHERAPP000001"
stop27() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; sleep 0.3; }
waitfor27() { for i in $(seq 1 80); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
oldapp() { # dir content-id -> an app folder under the old ID: ours (as 1.6 left it) or another app's
	mkdir -p "$1/homebrew/$OLDID/sce_sys" "$1/homebrew/$OLDID/sce_module"
	sed "s/$NEWID/$OLDID/g; s/$OURS/$2/" app/sce_sys/param.json >"$1/homebrew/$OLDID/sce_sys/param.json"
	echo old-eboot >"$1/homebrew/$OLDID/eboot.bin"; echo old-icon >"$1/homebrew/$OLDID/sce_sys/icon0.png"
}
snap() { (cd "$1/homebrew/$OLDID" && find . -type f -exec md5sum {} + | sort); }
inst27() {
	GENPLUS_PS5_ROOT=$1/root GENPLUS_PS5_HOMEBREW=$1/homebrew GENPLUS_PS5_APPMETA=$1/appmeta ASAN_OPTIONS=detect_leaks=0 timeout 60 "$INSTALLER" >>"$1/inst.txt" 2>&1
}
stop27
# a: our old version under the old ID: left exactly as it is, the new one installed beside it, the notification names it
T=$(newroot t27a); oldapp "$T" "$OURS"; mkdir -p "$T/appmeta/$OLDID"; echo old >"$T/appmeta/$OLDID/icon0.png"
snap "$T" >"$T/before.txt"
inst27 "$T" &
expect "waitfor27 $T/root/logs/installer.log 'listening on 127.0.0.1'" "installed, then stays as the helper"
expect "cmp -s $T/homebrew/$NEWID/eboot.bin tests/fake-eboot.bin && grep -q '\"titleId\": \"$NEWID\"' $T/homebrew/$NEWID/sce_sys/param.json" "the app installed as $NEWID"
expect "snap $T | cmp -s - $T/before.txt && grep -q old $T/appmeta/$OLDID/icon0.png" "the old folder $OLDID and its home-screen art: untouched"
expect "grep -q 'Its title ID is now $NEWID. The old version ($OLDID) is left alone: to remove it, delete its folder /data/homebrew/$OLDID' $T/inst.txt" "the notification names the old version and how to delete it"
stop27
# b: another app's folder under the old ID: untouched, and not named
T=$(newroot t27b); oldapp "$T" "$OTHER"; snap "$T" >"$T/before.txt"
inst27 "$T" &
expect "waitfor27 $T/root/logs/installer.log 'listening on 127.0.0.1'" "installed"
expect "snap $T | cmp -s - $T/before.txt && grep -q 'another app.s folder, left as it is' $T/root/logs/installer.log" "another app's $OLDID folder: untouched"
expect "! grep -q 'title ID is now' $T/inst.txt && cmp -s $T/homebrew/$NEWID/eboot.bin tests/fake-eboot.bin" "nothing said about it; ours installed as $NEWID"
stop27
# c: nothing under the old ID: a plain install
T=$(newroot t27c)
inst27 "$T" &
expect "waitfor27 $T/root/logs/installer.log 'listening on 127.0.0.1'" "installed"
expect "[ ! -e $T/homebrew/$OLDID ] && ! grep -q 'title ID is now' $T/inst.txt" "no old version: nothing made or said under $OLDID"
expect "! grep -q 'runtime error\|AddressSanitizer' $WORK/t27a/inst.txt $WORK/t27b/inst.txt $T/inst.txt" "no sanitizer reports"
stop27
fi

if want 28; then
echo "== 28. updates from GitHub's releases (Settings, SYSTEM, Updates): the helper checks, downloads, checks every file, installs"
T=$(newroot t28)
UPD="python3 tests/update_client.py $GENPLUS_HELPER_PORT"
stop28() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; pkill -f 'http.server 1[89][0-9][0-9][0-9]' 2>/dev/null; sleep 0.3; }
waitfor28() { for i in $(seq 1 80); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
stop28
SRV=$T/srv; mkdir -p "$SRV" "$T/appmeta/PPSA99921"; echo old >"$T/appmeta/PPSA99921/icon0.png"
SPORT=$((18000 + RANDOM % 1900))
(cd "$SRV" && exec python3 -m http.server $SPORT --bind 127.0.0.1 >/dev/null 2>&1) &
# the release: the installed app with a new eboot, a newer param.json, a new file; the old manifest lists a file that goes
release() { # tag contentVersion [bad]
	rm -rf "$T/rel" && mkdir -p "$T/rel" && cp -r "$T/homebrew/PPSA99921" "$T/rel/PPSA99921" && rm -f "$T/rel/PPSA99921/manifest.sha256" "$T/rel/PPSA99921/sce_sys/old.bin"
	echo "eboot $1" >"$T/rel/PPSA99921/eboot.bin"; echo "new art" >"$T/rel/PPSA99921/sce_sys/icon0.png"; echo extra >"$T/rel/PPSA99921/sce_sys/extra.bin"
	sed -i "s/\"contentVersion\": \"[0-9.]*\"/\"contentVersion\": \"$2\"/" "$T/rel/PPSA99921/sce_sys/param.json"
	python3 tools/make_release_zip.py "$T/rel/PPSA99921" PPSA99921 "$SRV/GenesisPlusGXPS5-$1-PPSA99921.zip" >/dev/null
	local sha size
	sha=$(sha256sum "$SRV/GenesisPlusGXPS5-$1-PPSA99921.zip" | cut -c1-64); size=$(stat -c %s "$SRV/GenesisPlusGXPS5-$1-PPSA99921.zip")
	[ -n "${3:-}" ] && sha=0000${sha:4}
	printf '{"tag_name":"%s","name":"Genesis Plus GX PS5 %s","assets":[{"name":"GenesisPlusGXPS5-%s.elf","size":1,"browser_download_url":"http://127.0.0.1:%s/x.elf"},{"name":"GenesisPlusGXPS5-%s-PPSA99921.zip","size":%s,"digest":"sha256:%s","browser_download_url":"http://127.0.0.1:%s/GenesisPlusGXPS5-%s-PPSA99921.zip"}]}' \
		"$1" "$1" "$1" $SPORT "$1" $size $sha $SPORT "$1" >"$SRV/latest.json"
}
# the app installed by the payload (1.7), which then stays as the helper; the updater asks the test server
GENPLUS_UPDATE_API=http://127.0.0.1:$SPORT/latest.json GENPLUS_PS5_ROOT=$T/root GENPLUS_PS5_HOMEBREW=$T/homebrew GENPLUS_PS5_APPMETA=$T/appmeta \
	ASAN_OPTIONS=detect_leaks=0 timeout 120 "$INSTALLER" >"$T/inst.txt" 2>&1 &
expect "waitfor28 $T/root/logs/installer.log 'listening on 127.0.0.1'" "the payload installed 1.7 and serves as the helper"
expect "[ \"\$($UPD status 1.7 | cut -d'|' -f1)\" = idle ]" "the updater answers: idle"
release v1.7 01.070.000
expect "$UPD check 1.7 --until uptodate,failed | grep -q '^uptodate|1.7|'" "the newest release is this version: up to date"
echo gone >"$T/homebrew/PPSA99921/sce_sys/old.bin"
printf '%s *sce_sys/old.bin\n' "$(sha256sum <"$T/homebrew/PPSA99921/sce_sys/old.bin" | cut -c1-64)" >"$T/homebrew/PPSA99921/manifest.sha256"
release v9.9 99.000.000 bad
expect "$UPD check 1.7 --until available,failed | grep -q '^available|9.9|'" "a newer release (9.9): available, with its size"
cp "$T/homebrew/PPSA99921/eboot.bin" "$T/eboot.before"
expect "$UPD install 1.7 --until done,failed | grep -q \"^failed|.*SHA-256 doesn't match\"" "a download whose SHA-256 isn't GitHub's: refused"
expect "cmp -s $T/homebrew/PPSA99921/eboot.bin $T/eboot.before && [ -z \"\$(find $T/homebrew -name '*.new')\" ]" "and nothing was changed"
release v9.9 99.000.000
expect "$UPD check 1.7 --until available,failed | grep -q '^available|9.9|'" "checked again"
expect "$UPD install 1.7 --until done,failed | grep -q '^done|9.9|'" "downloaded, every file checked, installed"
expect "grep -q 'eboot v9.9' $T/homebrew/PPSA99921/eboot.bin && grep -q '\"contentVersion\": \"99.000.000\"' $T/homebrew/PPSA99921/sce_sys/param.json" "the new eboot.bin and param.json in place"
expect "[ -f $T/homebrew/PPSA99921/sce_sys/extra.bin ] && [ ! -e $T/homebrew/PPSA99921/sce_sys/old.bin ] && grep -q 'sce_sys/extra.bin' $T/homebrew/PPSA99921/manifest.sha256" "a new file added, one the old manifest had removed, the manifest kept"
expect "grep -q 'new art' $T/appmeta/PPSA99921/icon0.png && [ -z \"\$(find $T/homebrew -name '*.new')\" ]" "the home screen's copy of the art refreshed; no .new files left"
expect "$UPD status 9.9 | grep -q '^done|'" "the result stays until the app is opened again"
stop28
(cd "$SRV" && exec python3 -m http.server $SPORT --bind 127.0.0.1 >/dev/null 2>&1) &
# the old payload sent again (an autoload): the newer version is left alone
GENPLUS_UPDATE_API=http://127.0.0.1:$SPORT/latest.json GENPLUS_PS5_ROOT=$T/root GENPLUS_PS5_HOMEBREW=$T/homebrew GENPLUS_PS5_APPMETA=$T/appmeta \
	ASAN_OPTIONS=detect_leaks=0 timeout 120 "$INSTALLER" >"$T/inst2.txt" 2>&1 &
expect "waitfor28 $T/inst2.txt 'a newer version is installed'" "an older payload sent again: says a newer version is installed"
expect "grep -q 'eboot v9.9' $T/homebrew/PPSA99921/eboot.bin && grep -q 'new art' $T/appmeta/PPSA99921/icon0.png" "and leaves the update (and its art) as they are"
expect "$UPD check 9.9 --until uptodate,available,failed | grep -q '^uptodate|9.9|'" "the app says which version it is: an older helper finds it up to date"
stop28
# the app: at start the daily check (the helper finds 9.9); Settings (Triangle), Up twice to "Updates" (it shows
# "Install 9.9"), Cross: the helper installs it
T2=$(newroot t28b)
(cd "$SRV" && exec python3 -m http.server $SPORT --bind 127.0.0.1 >/dev/null 2>&1) &
GENPLUS_UPDATE_API=http://127.0.0.1:$SPORT/latest.json GENPLUS_PS5_ROOT=$T2/root GENPLUS_PS5_HOMEBREW=$T2/homebrew GENPLUS_PS5_APPMETA=$T2/appmeta \
	ASAN_OPTIONS=detect_leaks=0 timeout 120 "$INSTALLER" >"$T2/inst.txt" 2>&1 &
waitfor28 $T2/root/logs/installer.log 'listening on 127.0.0.1'
$ROM "$T2/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_PS5_APPMETA=$T2/appmeta run "$T2" "0:0;30:$TRIANGLE;32:0;40:$UP;42:0;46:$UP;48:0;56:$CROSS;58:0;150:$CIRCLE;152:0;$(QUITAT 170)" "54,140")
expect "grep -q 'daily check asked of the helper' $T2/root/logs/boot.log && [ -f $T2/root/update-check.txt ]" "at start: the daily check asked of the helper"
expect "grep -q 'update install' $T2/root/logs/installer.log && grep -q 'eboot v9.9' $T2/homebrew/PPSA99921/eboot.bin" "Cross on \"Install 9.9\": the helper installs it"
expect "grep -q 'is available: Settings, SYSTEM, Updates' $T2/inst.txt $T2/root/logs/installer.log" "the daily check found 9.9: a notification says so"
nosan "$T2"
stop28
fi

if want 29; then
echo "== 29. a big library: the scan stays quick (a zip's CRC from its directory, each zip's system remembered)"
T=$(newroot t29)
mkdir -p "$T/root/roms/md"
$ROM "$T/one.md" ntsc >/dev/null
python3 - "$T/one.md" "$T/root/roms/md" <<'PY'
import os, random, sys, zipfile
rom = open(sys.argv[1], "rb").read()
random.seed(3)
words = "Sonic Streets Rage Golden Axe Shinobi Phantasy Star Ecco Gunstar Heroes Castle Vectorman Comix Zone".split()
for i in range(800):
    name = " ".join(random.sample(words, 3)) + " %04d (Hack)" % i
    with zipfile.ZipFile(os.path.join(sys.argv[2], name + ".zip"), "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(name + ".md", rom + bytes([i & 255, i >> 8]) * 512)
PY
scan_time() { python3 - "$1" <<'PY'
import re, sys
t = {}
for line in open(sys.argv[1], errors='replace'):
    m = re.match(r'\[\s*([0-9.]+)\] \[(boot|games)\] (Genesis Plus GX PS5 |800 ROM)', line)
    if m: t.setdefault(m.group(2), float(m.group(1)))
print('%.2f' % (t['games'] - t['boot']) if 'boot' in t and 'games' in t else 'none')
PY
}
rc=$(run "$T" "0:0;100:$OPTIONS;102:0;110:$CROSS;112:0" "")
first=$(scan_time $T/root/logs/boot.log)
expect "[ $rc = 0 ] && grep -q '\[games\] 800 ROM(s)' $T/root/logs/boot.log" "800 zipped ROMs found"
expect "[ \$(grep -c '^sys:' $T/root/covers/crc-cache.txt) = 800 ] && [ \$(grep -c '\.zip	[0-9]*	[0-9]*	[0-9A-F]\{8\}	' $T/root/covers/crc-cache.txt) = 800 ]" "each zip's system and CRC remembered"
rc=$(run "$T" "0:0;100:$OPTIONS;102:0;110:$CROSS;112:0" "")
second=$(scan_time $T/root/logs/boot.log)
expect "python3 -c 'import sys; sys.exit(0 if float(\"$first\") < 4 and float(\"$second\") < 2 else 1)'" "first scan ${first} s (under 4), the next ${second} s (under 2)"
nosan "$T"
fi

# a press of each button in turn, from frame $1, 8 frames apart: SEQ 200 $L3R3 $DOWN $CROSS
SEQ() { local f=$1 out="" b; shift; for b in "$@"; do out="$out;$f:$b;$((f + 2)):0"; f=$((f + 8)); done; echo "${out#;}"; }
TONE="python3 $PWD/tests/check_tone.py"
CD="python3 $PWD/tests/make_test_cd.py"

if want 30; then
echo "== 30. CD audio through MD+ (bin/cue, wav, CHD): the tones come out at their pitch, both channels, clean"
# tests/make_test_rom.py mdplus asks the MegaSD for track 2 (looped); the disc's track 2 is 1000 Hz left, 1500 Hz right
for kind in cue wcue; do
	T=$(newroot t30$kind)
	$ROM "$T/root/roms/mdp.md" mdplus >/dev/null
	$CD "$T/root/roms/mdp.$kind" --loop >/dev/null
	rc=$(GENPLUS_HOST_AUDIO_DUMP=$T/audio.raw run "$T" "0:0;$(QUITAT 300)" "" "$T/root/roms/mdp.md")
	expect "[ $rc = 0 ]" "MD+ $kind: exit code 0 (got $rc)"
	expect "$TONE $T/audio.raw >$T/tone.txt" "MD+ $kind: 1000 Hz left, 1500 Hz right, in tune and clean"
	sed 's/^/    /' $T/tone.txt
	nosan "$T"
done
# a CHD beside the ROM: with "CD add-on: MegaSD (MD+)" it plays (chdman's big-endian audio read right)...
T=$(newroot t30chd)
echo "add_on=1" >>"$T/root/genplus-ps5.ini"
$ROM "$T/root/roms/mdp.md" mdplus >/dev/null
$CD "$T/root/roms/mdp.chd" >/dev/null
rc=$(GENPLUS_HOST_AUDIO_DUMP=$T/audio.raw run "$T" "0:0;$(QUITAT 300)" "" "$T/root/roms/mdp.md")
expect "[ $rc = 0 ] && $TONE $T/audio.raw >$T/tone.txt" "MD+ chd (add-on MegaSD): the tones, in tune and clean"
sed 's/^/    /' $T/tone.txt
nosan "$T"
# ...with Auto it is taken for an MSU-MD disc (Sega CD): no MD+ sound -- the reason for the setting
T=$(newroot t30auto)
$ROM "$T/root/roms/mdp.md" mdplus >/dev/null
$CD "$T/root/roms/mdp.chd" >/dev/null
rc=$(GENPLUS_HOST_AUDIO_DUMP=$T/audio.raw run "$T" "0:0;$(QUITAT 300)" "" "$T/root/roms/mdp.md")
expect "[ $rc = 0 ] && ! $TONE $T/audio.raw >/dev/null" "MD+ chd with add-on Auto: not played as MD+ (documented)"
# the setting's row: Triangle -> Settings, Up from Shader to the add-on row is not fixed; the ini key is checked instead
expect "grep -q '^add_on=1$' $T/../t30chd/root/genplus-ps5.ini" "add_on is kept in the settings file"
nosan "$T"
fi

if want 31; then
echo "== 31. Sega CD with a stand-in BIOS: cue and chd boot, the region's BIOS, the RAM cart saved with a .bak"
for kind in cue chd; do
	T=$(newroot t31$kind)
	mkdir -p "$T/root/bios"
	$ROM "$T/root/bios/bios_CD_U.bin" cdbios >/dev/null
	$CD "$T/root/roms/Test (USA).$kind" --region U >/dev/null
	rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "90,130" "$T/root/roms/Test (USA).$kind")
	expect "[ $rc = 0 ] && grep -q 'running \"Test (USA)\" (Sega CD)' $T/root/logs/boot.log" "$kind: the disc boots as a Sega CD game"
	expect "$CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null && $CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null" "$kind: the BIOS runs (red), the pad reaches it (green)"
	nosan "$T"
done
# a European disc with only the European BIOS
T=$(newroot t31e)
mkdir -p "$T/root/bios"
$ROM "$T/root/bios/bios_CD_E.bin" cdbios >/dev/null
$CD "$T/root/roms/Test (Europe).cue" --region E >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 200)" "90" "$T/root/roms/Test (Europe).cue")
expect "[ $rc = 0 ] && grep -q 'running \"Test (Europe)\" (Sega CD)' $T/root/logs/boot.log && $CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null" "a European disc boots with bios_CD_E.bin"
nosan "$T"
# the RAM cart: the "BIOS" writes \$42 to its first byte; the next run erases it (\$FF while Cross is held): the file
# follows, and the cart as it was is kept in cart.brm.bak
T=$(newroot t31b)
mkdir -p "$T/root/bios"
$ROM "$T/root/bios/bios_CD_U.bin" cdbios >/dev/null
$CD "$T/root/roms/Test (USA).cue" >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 200)" "" "$T/root/roms/Test (USA).cue")
C=$T/root/saves/cart.brm
expect "[ -f $C ] && python3 -c 'import sys; sys.exit(0 if open(\"$C\",\"rb\").read()[0] == 0x42 else 1)'" "the RAM cart is saved"
expect "[ ! -e $C.bak ]" "no .bak while there was nothing to keep"
rc=$(run "$T" "0:0;20:$CROSS;$(QUITAT 200)" "" "$T/root/roms/Test (USA).cue")
expect "python3 -c 'import sys; sys.exit(0 if open(\"$C\",\"rb\").read()[0] == 0xFF and open(\"$C.bak\",\"rb\").read()[0] == 0x42 else 1)'" "the erase is saved; cart.brm.bak keeps the cart as it was"
nosan "$T"
fi

if want 32; then
echo "== 32. saves kept safe: the previous state, a damaged state refused, 10 save/load cycles, battery save .bak"
T=$(newroot t32)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$L2UP;105:0;150:$L2UP;155:0;$(QUITAT 200)" "" "$T/root/roms/test.md")
ST=$T/root/states/MegaDrive/test.state1
expect "[ $rc = 0 ] && [ -f $ST ] && [ -f $ST.prev ] && [ ! -e $ST.part ]" "a state saved over another keeps it as .prev"
# pause, Down 3 -> "Load the previous state (slot 1)", Cross
rc=$(run "$T" "0:0;$(SEQ 100 $L3R3 $DOWN $DOWN $DOWN $CROSS);$(QUITAT 200)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'load state 1 (previous): ok' $T/root/logs/boot.log" "the pause menu loads the previous state"
nosan "$T"
# a damaged (cut) state: refused, the game goes on
head -c 1000 $ST >$ST.cut && mv $ST.cut $ST
rc=$(run "$T" "0:0;100:$L2DOWN;105:0;$(QUITAT 200)" "190" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'load state 1 (.*): 1000 bytes, .*refused' $T/root/logs/boot.log && $CHECK $T/dump/flip00190.ppm 960 540 red >/dev/null" "a damaged state is refused and the game goes on"
nosan "$T"
# 10 saves and loads in a row
T=$(newroot t32c)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
pad="0:0"
for i in $(seq 0 9); do f=$((100 + i * 30)); pad="$pad;$f:$L2UP;$((f + 5)):0;$((f + 15)):$L2DOWN;$((f + 20)):0"; done
rc=$(run "$T" "$pad;$(QUITAT 450)" "440" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ \$(grep -c 'load state 1: ok' $T/root/logs/boot.log) = 10 ] && $CHECK $T/dump/flip00440.ppm 960 540 red >/dev/null" "10 save/load cycles: all loaded, the game still runs"
nosan "$T"
# battery RAM: the save as it was before this session's first write is kept as .srm.bak
T=$(newroot t32s)
$ROM "$T/root/roms/save.md" sram >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/save.md")
S=$T/root/saves/MegaDrive/save.srm
expect "[ -f $S ] && [ ! -e $S.bak ]" "a first battery save: nothing to keep"
rc=$(run "$T" "0:0;20:$CROSS;$(QUITAT 100)" "" "$T/root/roms/save.md")
expect "[ -f $S.bak ] && python3 -c 'import sys; sys.exit(0 if 0x42 in open(\"$S.bak\",\"rb\").read() and 0x42 not in open(\"$S\",\"rb\").read() else 1)'" "the game's erase is saved, the save before it kept as .srm.bak"
nosan "$T"
fi

if want 33; then
echo "== 33. settings for one game: kept in games/<system>/<game>.ini, the global ones untouched"
T=$(newroot t33)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
G=$T/root/games/MegaDrive/test.ini
# pause, Down 6 -> "Settings for this game", Cross: "Its own" (the menu stays), Circle: back to the game
rc=$(run "$T" "0:0;$(SEQ 100 $L3R3 $DOWN $DOWN $DOWN $DOWN $DOWN $DOWN $CROSS $CIRCLE);$(QUITAT 240)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ -f $G ] && grep -q \"this game's own settings\" $G" "the game gets its own settings file"
# its own shader: this game is drawn through it, another game and the global file aren't changed
sed -i 's/^shader=.*/shader=3/' $G
$ROM "$T/root/roms/other.md" ntsc >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q \"this game's own settings\" $T/root/logs/boot.log && grep -q 'shader crt-lottes-fast' $T/root/logs/boot.log" "the game runs with its own shader"
expect "grep -q '^shader=0$' $T/root/genplus-ps5.ini && grep -q '^shader=3$' $G" "the global file keeps shader=0"
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/other.md")
expect "[ $rc = 0 ] && ! grep -q 'shader crt-lottes-fast' $T/root/logs/boot.log" "another game uses the global settings"
# back to the global ones: the file goes
rc=$(run "$T" "0:0;$(SEQ 100 $L3R3 $DOWN $DOWN $DOWN $DOWN $DOWN $DOWN $CROSS $CIRCLE);$(QUITAT 240)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ ! -e $G ] && grep -q '^shader=0$' $T/root/genplus-ps5.ini" "\"The global ones\" removes the game's file"
nosan "$T"
fi

if want 34; then
echo "== 34. save protection: no backup, no overwrite; a state kept or not replaced; checksums"
# the battery save can't be backed up (its .bak is a folder): the new save goes beside it, the old one untouched
T=$(newroot t34)
$ROM "$T/root/roms/save.md" sram >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/save.md")
S=$T/root/saves/MegaDrive/save.srm
before=$(md5sum < $S)
mkdir -p "$S.bak/x"
rc=$(run "$T" "0:0;20:$CROSS;$(QUITAT 100)" "" "$T/root/roms/save.md")
expect "[ \"\$(md5sum < $S)\" = '$before' ] && [ -f $S.new ] && python3 -c 'import sys; sys.exit(0 if 0x42 not in open(\"$S.new\",\"rb\").read() else 1)'" "battery save: no backup -> the file is left alone, the new one is .srm.new"
nosan "$T"
# the Sega CD RAM cart, the same
T=$(newroot t34b)
mkdir -p "$T/root/bios"
$ROM "$T/root/bios/bios_CD_U.bin" cdbios >/dev/null
$CD "$T/root/roms/Test (USA).cue" >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 200)" "" "$T/root/roms/Test (USA).cue")
C=$T/root/saves/cart.brm
mkdir -p "$C.bak/x"
rc=$(run "$T" "0:0;20:$CROSS;$(QUITAT 200)" "" "$T/root/roms/Test (USA).cue")
expect "python3 -c 'import sys; sys.exit(0 if open(\"$C\",\"rb\").read()[0] == 0x42 and open(\"$C.new\",\"rb\").read()[0] == 0xFF else 1)'" "RAM cart: no backup -> cart.brm left alone (the core's own write at unload too), the new one is .new"
nosan "$T"
# a state whose old one can't be kept as .prev: nothing replaced
T=$(newroot t34c)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
ST=$T/root/states/MegaDrive/test.state1
before=$(md5sum < $ST)
mkdir -p "$ST.prev/x"
rc=$(run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
expect "[ \"\$(md5sum < $ST)\" = '$before' ] && [ ! -e $ST.part ] && grep -q 'could not keep the previous state.*left as it was' $T/root/logs/boot.log && grep -q 'save state 1: failed' $T/root/logs/boot.log" "state: the old one can't be kept -> the slot is left as it was, the save says failed"
rm -rf "$ST.prev"
# a state changed inside (same size): its CRC-32 refuses it
python3 - "$ST" <<'PY'
import sys
p = sys.argv[1]; d = bytearray(open(p, 'rb').read()); d[1000] ^= 0x55; open(p, 'wb').write(d)
PY
rc=$(run "$T" "0:0;100:$L2DOWN;105:0;$(QUITAT 150)" "140" "$T/root/roms/test.md")
expect "grep -q 'load state 1 .*CRC-32 [0-9a-f]*, the file says [0-9a-f]*: refused' $T/root/logs/boot.log && $CHECK $T/dump/flip00140.ppm 960 540 red >/dev/null" "state: one byte changed -> refused by its CRC-32, the game goes on"
# a state of 1.8 (no trailer, the core's size): still loads
rc=$(run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
python3 - "$ST" <<'PY'
import sys
p = sys.argv[1]; d = open(p, 'rb').read(); assert d[-16:-12] == b'GPXS'; open(p, 'wb').write(d[:-16])
PY
rc=$(run "$T" "0:0;100:$L2DOWN;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
expect "grep -q 'load state 1: ok (an older state without a checksum)' $T/root/logs/boot.log" "state: a 1.8 state (no checksum) still loads"
rc=$(run "$T" "0:0;100:$L2UP;105:0;120:$L2DOWN;125:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
expect "grep -q 'load state 1: ok (checksum ok)' $T/root/logs/boot.log" "state: a new state loads with its checksum checked"
nosan "$T"
# 200 save/load cycles in one session, every one checked
T=$(newroot t34d)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
pad="0:0"
for i in $(seq 0 199); do f=$((100 + i * 12)); pad="$pad;$f:$L2UP;$((f + 3)):0;$((f + 6)):$L2DOWN;$((f + 9)):0"; done
rc=$(MAXFLIPS=9000 run "$T" "$pad;$(QUITAT 2600)" "2590" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ \$(grep -c 'load state 1: ok (checksum ok)' $T/root/logs/boot.log) = 200 ] && $CHECK $T/dump/flip02590.ppm 960 540 red >/dev/null" "200 save/load cycles: all 200 checked and loaded, the game still runs"
nosan "$T"
fi

if want 35; then
echo "== 35. languages: English by default; Spanish, Portuguese (Brazil), French and German translated"
expect "python3 $PWD/tests/check_i18n.py $PWD/frontend/fe_i18n.cpp >/dev/null" "every translation has its five languages and the English format specifiers"
for L in 1 2 3 4; do
	T=$(newroot t35_$L)
	echo "language=$L" >>"$T/root/genplus-ps5.ini"
	$ROM "$T/root/roms/Alpha (USA).md" ntsc >/dev/null
	mkdir -p "$T/root/cheats/MegaDrive" # the cheat manager's list (its empty screen: group 85)
	printf 'cheats = 1\ncheat0_desc = "Infinite lives"\ncheat0_code = "FFA3BF:0003"\ncheat0_enable = false\n' \
		>"$T/root/cheats/MegaDrive/Alpha (USA).cht"
	# the settings screen scrolled through, then a game's pause menu (the cheat manager on the way: Down seven times)
	pad="0:0;20:$TRIANGLE;22:0"; f=30
	for i in $(seq 1 48); do pad="$pad;$f:$DOWN;$((f + 2)):0"; f=$((f + 6)); done
	pad="$pad;$((f + 4)):$CIRCLE;$((f + 6)):0;$((f + 20)):$CROSS;$((f + 22)):0"; f=$((f + 120))
	pad="$pad;$f:$L3R3;$((f + 2)):0"; f=$((f + 10))
	for i in $(seq 1 7); do pad="$pad;$f:$DOWN;$((f + 2)):0"; f=$((f + 8)); done
	pad="$pad;$f:$CROSS;$((f + 2)):0;$((f + 20)):$CIRCLE;$((f + 22)):0"; f=$((f + 30))
	for i in $(seq 1 6); do pad="$pad;$f:$DOWN;$((f + 2)):0"; f=$((f + 8)); done # past the last row (Netplay's since 2.3.0)
	pad="$pad;$((f + 10)):$UP;$((f + 12)):0;$((f + 20)):$CROSS;$((f + 22)):0" # ... and up to Quit
	rm -f $T/missing.txt
	rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "$pad" "")
	# what was shown untranslated: only names (the game's, the chips', the buttons') and texts already translated
	python3 - $T/missing.txt $PWD/frontend/fe_i18n.cpp > $T/untranslated.txt <<'PY'
import re, sys
src = open(sys.argv[2], encoding='utf-8').read()
translated = set(re.findall(r'"((?:[^"\\]|\\.)*)"', src))
spec = re.compile(r'%(?:%|[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z)?[diouxXeEfgGcsp])')
# a text printed from a translated format: the format as a pattern
formats = [re.compile('^' + ''.join('.*' if spec.fullmatch(part) else re.escape(part)
                                    for part in re.split('(' + spec.pattern + ')', f)) + '$')
           for f in translated if '%' in f]
names = {'Alpha (USA)', 'A', 'X', 'Y', 'Z', 'Mode', 'L1', 'R1', 'OPTIONS', 'MAME YM2612', 'English', 'Español',
         'Português (Brasil)', 'Français', 'Deutsch', 'Off', 'S-Video', 'RGB', '4:3', '16:9', 'GPU', 'CPU'}
for line in open(sys.argv[1], encoding='utf-8'):
    t = line.rstrip('\n')
    if t in translated or t in names or not re.search('[A-Za-z]{2}', t) or re.fullmatch(r'[\d%. ]+', t):
        continue
    if any(f.match(t) for f in formats):
        continue
    if re.search(r'Mega Drive {3}MD {3}', t) or t.startswith('↣') or t.endswith(' 1.8') or re.search(r'\(\w+ \d\)$', t):
        continue
    print(t)
PY
	expect "[ $rc = 0 ] && [ ! -s $T/untranslated.txt ]" "$(sed -n 1p $T/root/genplus-ps5.ini >/dev/null; echo language $L): every menu text shown is translated ($(head -c 200 $T/untranslated.txt | tr '\n' '|'))"
	nosan "$T"
done
# the network screens (2.1): Settings, Network shares with a share that does not connect, Add a share, the keyboard on
# Server (Circle closes it), the share type switched to NFS, Circle asks to discard (Up, Cross: discard), Connect again;
# back to the shelf: R1 to its Network tab (the share's state), Square scans again, L1 back, quit
for L in 1 2 3 4; do
	T=$(newroot t35net_$L)
	echo "language=$L" >>"$T/root/genplus-ps5.ini"
	echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
	$ROM "$T/root/roms/Alpha (USA).md" ntsc >/dev/null
	key() { pad="$pad;$f:$1;$((f + 2)):0"; f=$((f + ${2:-6})); } # one press, then the next one $2 flips later
	pad="0:0;20:$TRIANGLE;22:0"; f=30
	for i in $(seq 1 9); do key $UP; done
	key $CROSS 20; key $DOWN; key $CROSS 20; key $CROSS 20; key $CIRCLE 20
	key $UP; key $RIGHT 20; key $CIRCLE 20; key $UP; key $CROSS 20
	key $DOWN; key $CROSS 20; key $CIRCLE 20; key $CIRCLE 30
	key 800 30; key 8000 60; key 400 30
	key $OPTIONS 10; key $CROSS 10
	rm -f $T/missing.txt
	rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_NETFS_DIR=$T/nothing GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "$pad" "")
	python3 - $T/missing.txt $PWD/frontend/fe_i18n.cpp > $T/untranslated.txt <<'PY'
import re, sys
src = open(sys.argv[2], encoding='utf-8').read()
translated = set(re.findall(r'"((?:[^"\\]|\\.)*)"', src))
spec = re.compile(r'%(?:%|[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z)?[diouxXeEfgGcsp])')
formats = [re.compile('^' + ''.join('.*' if spec.fullmatch(part) else re.escape(part)
                                    for part in re.split('(' + spec.pattern + ')', f)) + '$')
           for f in translated if '%' in f]
# (the first walk's names and rules, and the network screens' names)
names = {'Alpha (USA)', 'A', 'X', 'Y', 'Z', 'Mode', 'L1', 'R1', 'OPTIONS', 'MAME YM2612', 'English', 'Español',
         'Português (Brasil)', 'Français', 'Deutsch', 'Off', 'S-Video', 'RGB', '4:3', '16:9', 'GPU', 'CPU',
         'SMB (Windows, Samba, NAS)', 'NFS', 'USB',
         'Mega Drive', 'Genesis', 'Sega CD', 'Mega-CD', 'Master System', 'Game Gear', 'SG-1000'}
try:
    lines = open(sys.argv[1], encoding='utf-8').read().splitlines()
except FileNotFoundError:
    lines = []
for t in lines:
    if t in translated or t in names or not re.search('[A-Za-z]{2}', t) or any(f.match(t) for f in formats):
        continue
    if re.search(r'Mega Drive {3}MD', t) or t.startswith('↣') or t.endswith(' 1.8') or re.search(r'\(\w+ \d\)$', t):
        continue
    print(t)
PY
	expect "[ $rc = 0 ] && grep -q 'network tab: scan again' $T/root/logs/boot.log && [ ! -s $T/untranslated.txt ]" "language $L: the network screens and the Network tab are translated ($(head -c 200 $T/untranslated.txt | tr '\n' '|'))"
	nosan "$T"
done
# English stays the default: no setting, English on the screen (the texts pass through as they are)
T=$(newroot t35en)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ ! -s $T/missing.txt ] && grep -q '^language=0$' $T/root/genplus-ps5.ini" "English by default (language=0): nothing is looked up"
fi

if want 36; then
echo "== 36. the GPU renderer (Vulkan, here on lavapipe): the picture, the shaders, the menus over the game"
T=$(newroot t36)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "90,130,205" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'renderer: GPU' $T/root/logs/boot.log" "the GPU renderer starts"
expect "$RECT $T/dump/flip00090.ppm $T/root/logs/boot.log red >/dev/null && $CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null" "the picture where the log says, Cross -> green"
expect "python3 -c \"import sys; d=open('$T/dump/flip00205.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; r=p[(540*w+300)*3]; sys.exit(0 if 40 < r < 80 else 1)\"" "the pause menu over the game: the game at a quarter behind it, as on the CPU (premultiplied surface)"
expect "[ ! -e $T/root/logs/gpu-starting ]" "the start marker is removed once a frame is on screen"
nosan "$T"
# a start that died while the GPU was being set up: the next one uses the CPU
T=$(newroot t36b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkdir -p $T/root/logs && touch $T/root/logs/gpu-starting
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "90" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q \"the last start with the GPU didn't reach the screen: this one uses the CPU\" $T/root/logs/boot.log && $CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null" "after a failed GPU start the CPU draws, and the game runs"
# every GPU shader draws the game (single- and multi-pass: Guest Advanced, Royale, ScaleFX, the Mega Bezel...)
for s in $(seq 1 26); do
	T=$(newroot t36s$s)
	echo "shader=$s" >>"$T/root/genplus-ps5.ini"
	$ROM "$T/root/roms/test.md" ntsc >/dev/null
	# (the Mega Bezel's 30 passes run at about 1 frame a second on lavapipe, a CPU: its run stops at frame 40)
	if [ $s -ge 25 ]; then mf=40; at=35; quit=""; else mf=400; at=90; quit=";$(QUITAT 100)"; fi
	# (the shader built before the next frame, as 1.9 did: here the picture is checked at a set frame)
	rc=$(GENPLUS_HOST_GPU_SYNC_BUILD=1 GENPLUS_HOST_GPU=1 MAXFLIPS=$mf run "$T" "0:0$quit" "$at" "$T/root/roms/test.md")
	name=$(grep -o 'shader [^:]*: [0-9]* pass' $T/root/logs/boot.log | head -1)
	expect "{ [ $rc = 0 ] || [ $mf = 40 ]; } && [ -n \"$name\" ] && python3 -c \"import sys; d=open('$T/dump/flip000$at.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if max(p[(y*w+960)*3] for y in range(440,640)) > 60 else 1)\"" "GPU $name: draws the game"
	expect "! grep -q 'runtime error\|AddressSanitizer' $T/out.txt" "GPU shader $s: no sanitizer reports"
done
fi

if want 37; then
echo "== 37. the performance log: a row a second, CD audio seen, the sound/picture drift flat"
T=$(newroot t37)
echo "perf_log=1" >>"$T/root/genplus-ps5.ini"
$ROM "$T/root/roms/mdp.md" mdplus >/dev/null
$CD "$T/root/roms/mdp.cue" --loop >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 1300)" "" "$T/root/roms/mdp.md")
P=$T/root/logs/perf-MegaDrive-mdp.csv
expect "[ $rc = 0 ] && [ -f $P ] && [ \$(grep -c '^[0-9]' $P) -ge 15 ]" "logs/perf-MegaDrive-mdp.csv: a row a second ($(grep -c '^[0-9]' $P 2>/dev/null) rows)"
expect "python3 - $P <<'PY'
import csv, sys
rows = [r for r in csv.DictReader(l for l in open(sys.argv[1]) if not l.startswith('#'))]
cd = [float(r['cd_audio_pct']) for r in rows[2:]]
drift = [float(r['av_drift_ms']) for r in rows]
sys.exit(0 if min(cd) > 90 and max(drift) - min(drift) < 5 else 1)
PY" "CD audio seen playing; the sound/picture drift stays within 5 ms over the run"
expect "grep -q '\[perf\] [0-9]* s, [0-9]* frames: core' $T/root/logs/boot.log" "a summary in boot.log when the game closes"
nosan "$T"
fi

if want 38; then
echo "== 38. 2.0: storage faults while a state is replaced; underruns; CHD read-ahead; GPU shader cache, parameters, your own presets, the shelf"
# the new state can't take its name: the old one is put back, untouched
T=$(newroot t38)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
ST=$T/root/states/MegaDrive/test.state1
before=$(md5sum < $ST)
rc=$(GENPLUS_HOST_FAIL_RENAME=from=state1.part run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && [ \"\$(md5sum < $ST)\" = '$before' ] && [ ! -e $ST.part ] && grep -q 'the old one is back, the slot is left as it was' $T/root/logs/boot.log" "fault: the new state can't take its name -> the old one is put back, unchanged"
# ... and the old one can't be put back either: it stays whole as .prev, the screen says so, the pause menu loads it
rc=$(GENPLUS_HOST_FAIL_RENAME=from=state1.part,from=state1.prev run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
expect "[ ! -e $ST ] && [ \"\$(md5sum < $ST.prev)\" = '$before' ] && grep -q 'nor the old one back.*whole in .*test.state1.prev' $T/root/logs/boot.log" "fault: nor the old one back -> it is whole in .prev, and the log says where"
rc=$(run "$T" "0:0;100:$L3R3;102:0;110:$DOWN;112:0;116:$DOWN;118:0;122:$DOWN;124:0;130:$CROSS;132:0;$(QUITAT 200)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'load state 1 (previous): ok' $T/root/logs/boot.log" "the pause menu's Load the previous state brings it back"
# an empty slot whose new state can't take its name: stays empty, nothing left behind
T=$(newroot t38b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_FAIL_RENAME=from=state1.part run "$T" "0:0;100:$L2UP;105:0;$(QUITAT 150)" "" "$T/root/roms/test.md")
ST=$T/root/states/MegaDrive/test.state1
expect "[ ! -e $ST ] && [ ! -e $ST.part ] && [ ! -e $ST.prev ] && grep -q 'the slot stays empty' $T/root/logs/boot.log" "fault on an empty slot: it stays empty, no stray file"
nosan "$T"
# underruns: time on the shelf (no game, no sound fed) is not counted
T=$(newroot t38c)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
rc=$(GENPLUS_HOST_REALTIME=1 run "$T" "0:0;$(SHELFQUIT_AT 200)" "")
expect "[ $rc = 0 ] && grep -q '\[audio\] closed, 0 underruns' $T/root/logs/boot.log" "3 s on the shelf: 0 underruns counted ($(grep -o 'closed, [0-9]* underruns' $T/root/logs/boot.log))"
# CHD: hunks decompressed ahead on their own thread
T=$(newroot t38d)
printf 'add_on=1\nperf_log=1\n' >>"$T/root/genplus-ps5.ini"
$ROM "$T/root/roms/mdp.md" mdplus >/dev/null
$CD "$T/root/roms/mdp.chd" --loop >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 900)" "" "$T/root/roms/mdp.md")
expect "[ $rc = 0 ] && python3 - $T/root/logs/boot.log <<'PY'
import re, sys
m = re.search(r'\[perf\] CHD: (\d+) hunk\(s\) read, (\d+) decompressed ahead', open(sys.argv[1]).read())
sys.exit(0 if m and int(m.group(1)) >= 10 and int(m.group(2)) >= int(m.group(1)) * 3 // 4 else 1)
PY" "CHD: most hunks decompressed ahead ($(grep -o 'CHD: [0-9]* hunk.*' $T/root/logs/boot.log | head -1))"
nosan "$T"
# GPU: a shader built in the background (the plain picture meanwhile), the pipeline cache saved
T=$(newroot t38e)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
sed -i 's/^shader=.*/shader=1/' $T/root/genplus-ps5.ini
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'built in the background' $T/root/logs/boot.log && [ -s $T/root/cache/gpu-pipelines.bin ]" "GPU: the shader built in the background, the pipeline cache saved (cache/gpu-pipelines.bin)"
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'pipeline cache: [0-9]* KiB from' $T/root/logs/boot.log && head -c 8 $T/root/cache/gpu-pipelines.bin | grep -q GPXPCAC1" "GPU: the next start reads the cache back (2.2.2: tagged with the app's version)"
# 2.2.2: an earlier version's cache file (on a PS5 every shader build failed with one, until it was deleted): not read
cp $T/root/cache/gpu-pipelines.bin $T/cache.ok
{ tail -c +33 $T/cache.ok; head -c 64 /dev/zero; } >$T/root/cache/gpu-pipelines.bin # (2.2.1's: the driver's data alone)
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'pipeline cache: .* is another version.s (or damaged): not read, started empty' $T/root/logs/boot.log && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log && ! grep -q 'could not be set up' $T/root/logs/boot.log && head -c 8 $T/root/cache/gpu-pipelines.bin | grep -q GPXPCAC1" "an earlier version's cache file (no tag): not read, the shader built, the file written again with the tag"
{ printf 'GPXPCAC10.0.0'; head -c 19 /dev/zero; tail -c +33 $T/cache.ok; } >$T/root/cache/gpu-pipelines.bin
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'pipeline cache: .* is another version.s (or damaged): not read, started empty' $T/root/logs/boot.log && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log" "a cache file tagged with another version: not read"
# 2.2.2: a cache file of this version that makes the build fail (GENPLUS_HOST_GPU_CACHE_FAILS, as on that PS5): the cache
# starts over (the file removed) and the shader is built again, at once, with no message
cp $T/cache.ok $T/root/cache/gpu-pipelines.bin
rc=$(GENPLUS_HOST_GPU_CACHE_FAILS=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 120)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'could not be set up with the saved pipeline cache: the cache started over' $T/root/logs/boot.log && [ \$(grep -c 'shader crt-easymode built in the background' $T/root/logs/boot.log) = 2 ] && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log && grep -q 'pipeline cache saved' $T/root/logs/boot.log && ! grep -q 'could not be set up: the plain picture' $T/root/logs/boot.log" "a cache that makes the build fail: dropped, the shader built again and used, the cache saved again"
# ... and one that makes the start's own build fail (the surface's pass): the same, and the GPU still draws
cp $T/cache.ok $T/root/cache/gpu-pipelines.bin
rc=$(GENPLUS_HOST_GPU_CACHE_FAILS_INIT=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'the surface.s pass could not be set up with the saved pipeline cache: the cache started over' $T/root/logs/boot.log && ! grep -q 'set-up failed' $T/root/logs/boot.log && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log" "a cache that makes the start's build fail: dropped, the GPU still draws"
# ... and one that makes the shelf's quads fail: tried with an empty cache first, the saved one dropped only if that works
cp $T/cache.ok $T/root/cache/gpu-pipelines.bin
rc=$(GENPLUS_HOST_GPU_CACHE_FAILS_SCENE=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'the shelf.s quads could not be set up with the saved pipeline cache: the cache started over' $T/root/logs/boot.log && grep -q 'shelf self-test (format' $T/root/logs/boot.log && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log && grep -q 'pipeline cache saved' $T/root/logs/boot.log && head -c 8 $T/root/cache/gpu-pipelines.bin | grep -q GPXPCAC1" "a cache that makes the shelf's quads fail: dropped, the quads built again, the cache saved again"
cp $T/cache.ok $T/root/cache/gpu-pipelines.bin
# (with GENPLUS_HOST_GPU_CACHE_FAILS too: the game's shader then finds the saved cache still loaded, and drops it itself)
rc=$(GENPLUS_HOST_GPU_CACHE_FAILS_SCENE=2 GENPLUS_HOST_GPU_CACHE_FAILS=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 120)" "" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'pipeline cache: [0-9]* KiB from' $T/root/logs/boot.log && ! grep -q 'the shelf.s quads could not be set up' $T/root/logs/boot.log && ! grep -q 'shelf self-test (format' $T/root/logs/boot.log && grep -q 'shader crt-easymode could not be set up with the saved pipeline cache: the cache started over' $T/root/logs/boot.log && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log && head -c 8 $T/root/cache/gpu-pipelines.bin | grep -q GPXPCAC1" "... the quads failing on their own: the cache kept (the game's shader still finds it), the shelf on the CPU"
# Settings -> Shader parameters: Right three times on the first one, kept in shader-params.ini, read at the next start
P="0:0;60:$L3R3;62:0"; f=70
for i in 1 2 3 4 5; do P="$P;$f:$DOWN;$((f + 2)):0"; f=$((f + 6)); done
P="$P;$f:$CROSS;$((f + 2)):0"; f=$((f + 10)); P="$P;$f:$DOWN;$((f + 2)):0"; f=$((f + 6)); P="$P;$f:$CROSS;$((f + 2)):0"; f=$((f + 10))
for i in 1 2 3; do P="$P;$f:$RIGHT;$((f + 2)):0"; f=$((f + 6)); done
SHOT=$f; f=$((f + 4)); P="$P;$f:$CIRCLE;$((f + 2)):0"; f=$((f + 10)); P="$P;$f:$CIRCLE;$((f + 2)):0"; f=$((f + 10)); P="$P;$f:$CIRCLE;$((f + 2)):0"
rc=$(GENPLUS_HOST_GPU=1 run "$T" "$P;$(QUITAT $((f + 30)))" "$SHOT" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q '^crt-easymode	SHARPNESS_H	0.65$' $T/root/shader-params.ini" "Shader parameters: Sharpness Horizontal 0.50 -> 0.65 (three steps), saved"
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/test.md")
expect "grep -q '1 shader parameter(s) set in the menu' $T/root/logs/boot.log" "... and read back at the next start"
nosan "$T"
# your own presets: <root>/shaders/*.slangp compiled on the console when picked; a broken one says why, the game goes on
T=$(newroot t38f)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkdir -p $T/root/shaders/mine
cp -r shaders/slang/crt/crt-easymode.slangp shaders/slang/crt/shaders $T/root/shaders/mine/ 2>/dev/null
mkdir -p $T/root/shaders/mine/shaders && cp shaders/slang/crt/shaders/crt-easymode.slang $T/root/shaders/mine/shaders/
printf 'shaders = 1\nshader0 = broken.slang\n' >$T/root/shaders/broken.slangp
printf '#version 450\n#pragma stage vertex\nvoid main() { gl_Position = vec4(0); this does not compile }\n#pragma stage fragment\nlayout(location = 0) out vec4 F;\nvoid main() { F = vec4(1); }\n' >$T/root/shaders/broken.slang
n=$(grep -c '^[^#_].* = ' shaders/presets.txt)
# the shader list: the built-in ones, then broken (a lone .slang: listed too), broken.slangp, mine/crt-easymode
sed -i "s/^shader=.*/shader=$((n + 3))/" $T/root/genplus-ps5.ini
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 120)" "100" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'your preset mine/crt-easymode: 1 pass(es)' $T/root/logs/boot.log && grep -q 'shader mine/crt-easymode: 1 pass(es)' $T/root/logs/boot.log" "your own preset (shaders/mine/crt-easymode.slangp): compiled on the console, used"
expect "python3 -c \"import sys; d=open('$T/dump/flip00100.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if max(p[(y*w+960)*3] for y in range(440,640)) > 60 else 1)\"" "... and it draws the game"
sed -i "s/^shader=.*/shader=$((n + 2))/" $T/root/genplus-ps5.ini
rc=$(GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 120)" "30,100" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q 'your preset broken (.*) could not be used: pass 0' $T/root/logs/boot.log && grep -q 'could not be set up: the plain picture' $T/root/logs/boot.log && $CHECK $T/dump/flip00100.ppm 960 540 red >/dev/null" "a broken preset of your own: the log says why, the plain picture, the game goes on"
# 2.2.2: the frontend gives the shader every frame, and 2.2.1 built a failed one again at once, frame after frame
# ("Preparing the shader..." on the screen for good, reported on a PS5); now once, a message says so (bottom left), and
# no "too heavy" for it (built twice at most: once more with the pipeline cache started over, as the run before saved one)
expect "[ \$(grep -c 'shader broken built in the background' $T/root/logs/boot.log) -le 2 ] && [ \$(grep -c 'could not be set up: the plain picture' $T/root/logs/boot.log) = 1 ] && ! grep -q 'suggested a lighter one' $T/root/logs/boot.log" "... built once (twice with a cache), not again every frame (2.2.1: for good)"
expect "python3 -c \"import sys; d=open('$T/dump/flip00030.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if sum(1 for y in range(990,1040) for x in range(600,1000) if min(p[(y*w+x)*3:(y*w+x)*3+3]) > 200) > 50 else 1)\"" "... and the screen says so"
nosan "$T"
# 2.2.2: a shader that takes long to build (as on the console): the plain picture meanwhile, with nothing on the screen
# (the user's choice: 2.0 to 2.2.1 said "Preparing the shader...")
T=$(newroot t38f2)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
sed -i "s/^shader=.*/shader=1/" $T/root/genplus-ps5.ini
rc=$(GENPLUS_HOST_GPU_BUILD_MS=1500 GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 200)" "20" "$T/root/roms/test.md")
white_bl() { python3 -c "import sys; d=open('$1','rb').read().split(b'\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if sum(1 for y in range(990,1040) for x in range(60,250) if min(p[(y*w+x)*3:(y*w+x)*3+3]) > 200) > 50 else 1)"; }
expect "[ $rc = 0 ] && grep -q 'shader crt-easymode built in the background in [12]\.' $T/root/logs/boot.log && grep -q 'shader crt-easymode: 1 pass(es)' $T/root/logs/boot.log && [ -s $T/dump/flip00020.ppm ] && $CHECK $T/dump/flip00020.ppm 960 540 red >/dev/null && ! white_bl $T/dump/flip00020.ppm" "a slow build: the plain picture and no note on the screen while it builds, then the shader"
nosan "$T"
# the shelf drawn by the GPU: the same picture as the CPU's
T=$(newroot t38g)
mkdir -p $T/root/roms/MegaDrive $T/root/covers
for g in Alpha Bravo Charlie; do $ROM "$T/root/roms/MegaDrive/$g.md" ntsc >/dev/null; done
python3 - $T/root/covers <<'PY'
import sys, zlib, struct
def png(path, w, h, f):
    raw = b''.join(b'\0' + bytes(c for x in range(w) for c in f(x, y)) for y in range(h))
    ch = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(raw)) + ch(b'IEND', b''))
for i, n in enumerate(['Alpha', 'Bravo', 'Charlie']):
    png('%s/%s.png' % (sys.argv[1], n), 180, 256, lambda x, y, i=i: ((x * 255 // 180) if i != 1 else 40, y, 200 if (x // 20 + y // 20) % 2 else 60))
PY
# (in real time: the backdrop follows the selection after a moment, and fades in)
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(SHELFQUIT_AT 160)" "150")
mv $T/dump/flip00150.ppm $T/gpu.ppm 2>/dev/null
expect "[ $rc = 0 ] && grep -q 'shelf\] drawn by the GPU' $T/root/logs/boot.log" "the shelf: drawn by the GPU when the GPU renders"
expect "grep -q 'shelf self-test (format [0-9]*): flat quad [0-9]*,[0-9]*,2[0-9][0-9] (want blue), perspective quad 2[0-9][0-9],' $T/root/logs/boot.log && grep -q 'gpu\] shelf scene: [0-9]* quad(s) drawn' $T/root/logs/boot.log" "the shelf's self-test at start: the quads come out (flat and in perspective), and the log says what is drawn"
rc=$(GENPLUS_HOST_REALTIME=1 run "$T" "0:0;$(SHELFQUIT_AT 160)" "150")
expect "python3 - $T/gpu.ppm $T/dump/flip00150.ppm <<'PY'
import sys
def load(p):
    d = open(p, 'rb').read().split(b'\n', 3); return d[3]
a, b = load(sys.argv[1]), load(sys.argv[2])
diff = sum(1 for i in range(0, len(a), 3 * 7) if abs(a[i] - b[i]) + abs(a[i + 1] - b[i + 1]) + abs(a[i + 2] - b[i + 2]) > 60)
sys.exit(0 if diff * 7 * 3 < len(a) * 0.01 else 1)
PY" "... the same picture as the CPU's (under 1% of pixels differ)"
nosan "$T"
fi

# ---- network shares and the shelf's storage tabs (2.1, from Snes9x PS5: thatboialex's pull request #3) ----
# host/netfs_dirbackend.cpp turns every address in shares.txt into a folder on this machine (GENPLUS_HOST_NETFS_DIR);
# the app is the real one. The shelf looks for a connected share twice a second of wall time, so these runs are
# paced (GENPLUS_HOST_REALTIME). netfs's own unit tests (test-netfs here; test-nfs, test-tabs and smb-test in the
# Makefile) need no app.
L1=400; R1=800; SQUARE=8000

if want 39; then
echo "== 39. netfs: share addresses and redaction, routing, the libc --wrap layer, minizip and zlib on a share, the watchdog (in-memory share)"
NETFS_OUT=$(ASAN_OPTIONS=detect_leaks=1 timeout 120 "$PWD/build/host/test-netfs" 2>&1)
NETFS_RC=$?
echo "$NETFS_OUT" | tail -3 | sed 's/^/  /'
expect "[ $NETFS_RC = 0 ]" "netfs: every check passes"
expect "! echo \"\$NETFS_OUT\" | grep -q 'runtime error\|Sanitizer'" "no sanitizer reports"
fi

if want 40; then
echo "== 40. games on a share: on the shelf, a cartridge started from it, Sega CD discs (cue, chd) and MD+ CD audio streamed from it"
# a. a Mega Drive cartridge on an SMB share: listed, started from the shelf (read whole), its save state on the console
T=$(newroot t40)
mkdir -p "$T/share/MegaDrive"
$ROM "$T/share/MegaDrive/Net Game (USA).md" ntsc >/dev/null
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$CROSS;152:0;280:$CROSS;320:0;340:$L2UP;345:0;$(QUITAT 400)" "300")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q '\[net\] 1 share(s) in shares.txt' $T/root/logs/boot.log" "shares.txt was read"
expect "grep -q '\[net\] Connected to smb://10.0.0.5/games' $T/root/logs/boot.log" "the share connected"
expect "grep -q 'loading /smb/10.0.0.5/games/MegaDrive/Net Game (USA).md' $T/root/logs/boot.log && grep -q 'running \"Net Game (USA)\" (Mega Drive)' $T/root/logs/boot.log" "the game was started from the share"
expect "$CHECK $T/dump/flip00300.ppm 960 540 green >/dev/null" "it runs (Cross -> green)"
expect "[ -f '$T/root/states/MegaDrive/Net Game (USA).state1' ] && [ ! -e '$T/share/states' ] && [ \$(find $T/share -type f | wc -l) = 1 ]" "its state is on the console, nothing is written to the share"
expect "grep -q 'last_rom=/smb/10.0.0.5/games/MegaDrive/Net Game (USA).md' $T/root/genplus-ps5.ini" "the shelf remembers it"
nosan "$T"
# b. Sega CD discs on an NFS share (the BIOS on the console): the core reads the disc through netfs while it runs
for kind in cue chd; do
	T=$(newroot t40$kind)
	mkdir -p "$T/root/bios" "$T/share/SegaCD"
	$ROM "$T/root/bios/bios_CD_U.bin" cdbios >/dev/null
	$CD "$T/share/SegaCD/Test (USA).$kind" --region U >/dev/null
	echo "nfs://10.0.0.5/export/sega" >"$T/root/shares.txt"
	rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$CROSS;152:0;300:$CROSS;340:0;$(QUITAT 400)" "290,330")
	expect "[ $rc = 0 ] && grep -q 'loading /nfs/10.0.0.5/export/sega/SegaCD/Test (USA).$kind' $T/root/logs/boot.log && grep -q 'running \"Test (USA)\" (Sega CD)' $T/root/logs/boot.log" "$kind on a share: the disc boots as a Sega CD game"
	expect "$CHECK $T/dump/flip00290.ppm 960 540 red >/dev/null && $CHECK $T/dump/flip00330.ppm 960 540 green >/dev/null" "$kind on a share: the BIOS runs (red), the pad reaches it (green)"
	nosan "$T"
done
# c. CD audio while the game runs: an MD+ cartridge and its disc on the share, track 2 streamed (netfs's blocks and read-ahead)
for kind in cue chd; do
	T=$(newroot t40mdp$kind)
	mkdir -p "$T/share"
	[ $kind = chd ] && echo "add_on=1" >>"$T/root/genplus-ps5.ini"
	$ROM "$T/share/mdp.md" mdplus >/dev/null
	$CD "$T/share/mdp.$kind" --loop >/dev/null
	echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
	rc=$(GENPLUS_HOST_AUDIO_DUMP=$T/audio.raw GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$CROSS;152:0;$(QUITAT 500)" "")
	expect "[ $rc = 0 ] && $TONE $T/audio.raw >$T/tone.txt" "MD+ $kind on a share: 1000 Hz left, 1500 Hz right, in tune and clean"
	sed 's/^/    /' $T/tone.txt
	nosan "$T"
done
# the same with 200 ms on every read, as a slow link: the game waits for the block it seeks to (logged), then plays on
T=$(newroot t40slow)
mkdir -p "$T/share"
$ROM "$T/share/mdp.md" mdplus >/dev/null
$CD "$T/share/mdp.cue" --loop >/dev/null
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_NETFS_DELAY_MS=200 GENPLUS_HOST_AUDIO_DUMP=$T/audio.raw GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$CROSS;152:0;$(QUITAT 500)" "")
expect "[ $rc = 0 ] && grep -q 'smb://10.0.0.5/games: waited for mdp.bin in realtime (#1)' $T/root/logs/boot.log" "a slow link: the wait for the disc is logged"
expect "$TONE $T/audio.raw >$T/tone.txt" "and the track still plays at its pitch (after a gap while it waited)"
sed 's/^/    /' $T/tone.txt
nosan "$T"
# d. a share that does not connect: the shelf still works and says why; a game on it that is gone says so too
T=$(newroot t40f)
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_NETFS_DIR="$T/nothing" run "$T" "0:0;100:$OPTIONS;102:0;110:$CROSS;112:0" "")
expect "[ $rc = 0 ] && grep -q '\[games\] 0 ROM(s)' $T/root/logs/boot.log" "a share that does not connect leaves the shelf working"
expect "grep -q '\[net\] The folder games is not on 10.0.0.5' $T/root/logs/boot.log" "and says why"
nosan "$T"
# e. shares.txt: written with its comments when missing; a bad line is named in the log, never its text
T=$(newroot t40n)
rc=$(run "$T" "0:0;$(SHELFQUIT_AT 40)" "")
expect "[ $rc = 0 ] && grep -q '^# Genesis Plus GX PS5 network shares' $T/root/shares.txt && ! grep -q '^smb://\|^nfs://' $T/root/shares.txt" "a commented shares.txt is written when there is none"
printf 'smb://bob@10.0.0.5/games?password=Hunter2x\nftp://10.0.0.5/x?password=Hunter2y\n' >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_NETFS_DIR="$T/nothing" run "$T" "0:0;$(SHELFQUIT_AT 40)" "")
expect "[ $rc = 0 ] && grep -q 'shares.txt line 2: ' $T/root/logs/boot.log" "a line that is not an address is named by its number"
expect "! grep -rq 'Hunter2' $T/root/logs $T/out.txt" "no password in a log or on stdout"
nosan "$T"
fi

if want 41; then
echo "== 41. a game on a share with a made-up file name is named by its CRC in the background, its cover follows; a zip's system too"
T=$(newroot t41)
MDREPO=Sega_-_Mega_Drive_-_Genesis
mkdir -p "$T/srv/$MDREPO/Named_Boxarts" "$T/share/misc"
python3 - "$T/srv/$MDREPO/Named_Boxarts" <<'PY'
import sys
from PIL import Image
Image.new('RGB', (512, 357), (0, 255, 0)).save(sys.argv[1] + '/Streets of Rage 2 (Europe).png')
open(sys.argv[1] + '/Streets of Rage 2 (USA).png', 'w').write('Streets of Rage 2 (Europe).png')
PY
$ROM "$T/share/sor2.md" ntsc >/dev/null
python3 tests/forge_crc.py "$T/share/sor2.md" $(grep -P "^md\t[0-9A-F]{8}\tStreets of Rage 2 \(USA\)$" frontend/data/nointro.tsv | cut -f2) >/dev/null
# a Game Gear game in a zip, in a folder whose name says nothing: listed as a Mega Drive game until its zip is read
$ROM "$T/gg.gg" >/dev/null
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.write(sys.argv[2],'Pocket.gg'); z.close()" "$T/share/misc/pocket.zip" "$T/gg.gg"
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
PORT=18082
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
sleep 1
rc=$(OFFLINE= COVER_URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png" GENPLUS_HOST_REALTIME=1 MAXFLIPS=420 GENPLUS_HOST_NETFS_DIR="$T/share" \
	run "$T" "0:0" "400")
kill $SRVPID 2>/dev/null
expect "grep -q '\[games\] naming 2 network ROM(s) by CRC' $T/root/logs/boot.log" "the pass was started for the two games the scan did not read"
expect "grep -q 'sor2.md \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log" "the next scan names the cartridge by its CRC"
expect "grep -q 'misc/pocket.zip \[md\]' $T/root/logs/boot.log && grep -q 'misc/pocket.zip \[gg\]' $T/root/logs/boot.log" "the zip moves to the Game Gear once its directory was read"
expect "grep -q '/smb/10.0.0.5/games/sor2.md' $T/root/covers/crc-cache.txt && grep -q '^sys:/smb/10.0.0.5/games/misc/pocket.zip' $T/root/covers/crc-cache.txt" "both are kept for the next start"
expect "[ -f '$T/root/covers/MegaDrive/Streets of Rage 2 (USA).png' ]" "the cover of the game named late was downloaded"
nosan "$T"
# the next start reads nothing over the network: the cache names both
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=200 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0" "")
expect "[ \$(grep -c 'sor2.md \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log) -ge 1 ] && grep -q 'misc/pocket.zip \[gg\]' $T/root/logs/boot.log && ! grep -q 'naming .* network ROM' $T/root/logs/boot.log" "the next start: named from the cache, no pass needed"
nosan "$T"
# a read error while the share stays connected (a link that drops, the watchdog, the shares connected again) is not the file's
# fault: nothing is remembered, the zip stays on the shelf, and the next start reads both again. A .cue sheet's track list is
# cached (a scan again doesn't read every sheet of the share once more): its track stays off the shelf when the sheet can't be read.
T=$(newroot t41e)
mkdir -p "$T/share/misc" "$T/share/SegaCD"
$ROM "$T/share/sor2.md" ntsc >/dev/null
python3 tests/forge_crc.py "$T/share/sor2.md" $(grep -P "^md\t[0-9A-F]{8}\tStreets of Rage 2 \(USA\)$" frontend/data/nointro.tsv | cut -f2) >/dev/null
$ROM "$T/gg.gg" >/dev/null
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.write(sys.argv[2],'Pocket.gg'); z.close()" "$T/share/misc/pocket.zip" "$T/gg.gg"
printf 'FILE "Disc (Track 01).bin" BINARY\r\n  TRACK 01 MODE1/2352\r\n    INDEX 01 00:00:00\r\n' >"$T/share/SegaCD/Disc (USA).cue"
head -c 4096 /dev/zero >"$T/share/SegaCD/Disc (Track 01).bin"
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_NETFS_EIO=sor2.md,pocket.zip GENPLUS_HOST_REALTIME=1 MAXFLIPS=400 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0" "")
expect "grep -q 'network CRC pass: 2 ROM(s) read\$' $T/root/logs/boot.log" "read errors: the pass tried both"
expect "! grep -q 'sor2.md.*fail' $T/root/covers/crc-cache.txt && ! grep -q '^sys:.*pocket.zip' $T/root/covers/crc-cache.txt" "and remembered no failure"
expect "[ \$(grep -c 'misc/pocket.zip \[md\]' $T/root/logs/boot.log) -ge 2 ]" "the zip is still on the shelf after the pass"
expect "grep -q '^cue:/smb/10.0.0.5/games/SegaCD/Disc (USA).cue' $T/root/covers/crc-cache.txt && grep -q 'SegaCD/Disc (USA).cue \[scd\]' $T/root/logs/boot.log && ! grep -q 'Track 01).bin \[' $T/root/logs/boot.log" "the sheet's track list is cached, its track is not a game"
nosan "$T"
rc=$(GENPLUS_HOST_NETFS_EIO=.cue GENPLUS_HOST_REALTIME=1 MAXFLIPS=400 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0" "")
expect "grep -q 'sor2.md \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log && grep -q 'misc/pocket.zip \[gg\]' $T/root/logs/boot.log" "the next start reads both again and names them"
expect "grep -q 'SegaCD/Disc (USA).cue \[scd\]' $T/root/logs/boot.log && ! grep -q 'Track 01).bin \[' $T/root/logs/boot.log" "the sheet is not read again (it can't be now): its track is still not a game"
nosan "$T"
# Settings (Triangle) while the pass reads a ROM (3 s a read): the pass stops first (Settings > Network shares may connect the shares
# again, which needs no other netfs call running); the ROM it was reading is read again once Settings is left
T=$(newroot t41s)
mkdir -p "$T/share"
$ROM "$T/share/sor2.md" ntsc >/dev/null
python3 tests/forge_crc.py "$T/share/sor2.md" $(grep -P "^md\t[0-9A-F]{8}\tStreets of Rage 2 \(USA\)$" frontend/data/nointro.tsv | cut -f2) >/dev/null
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_NETFS_DELAY_MS=3000 GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;60:$TRIANGLE;62:0;90:$CIRCLE;92:0" "")
expect "grep -q 'network CRC pass: 0 ROM(s) read (stopped)' $T/root/logs/boot.log" "Settings stops the pass while it reads"
expect "grep -q 'sor2.md \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log" "and, once Settings is left, the ROM it was reading is read again and named"
nosan "$T"
fi

if want 42; then
echo "== 42. the Network shares screen: add, change, test and remove a share with the on-screen keyboard (Settings, Network shares)"
# tests/osk_pad.py turns the steps into a pad script (the keyboard's layout is its model). Settings is Triangle on the shelf; Up nine
# times from Shader reaches Network shares (Back, Updates, Debug logs, Performance log, Renderer, Language, RetroAchievements,
# Download all borders, Network shares). Every run
# ends: Circle twice, OPTIONS, Cross.
net_pad() { python3 tests/osk_pad.py 2>/dev/null; }
net_quit='press CIRCLE 2
press OPTIONS
wait 8
press CROSS'
# a. a new share: server, share, folder with a space, user, a password that needs Shift and both kinds of symbols
T=$(newroot t42)
mkdir -p "$T/share"
PAD=$(net_pad <<STEPS
frame 40
press TRIANGLE
press UP 9
press CROSS
press CROSS
field 10.0.0.5
press DOWN
field games
press DOWN
field Mega Drive
press DOWN
field jason
press DOWN
field Zq9@pw&1
press DOWN 6
press CROSS
wait 20
$net_quit
STEPS
)
rc=$(GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "$PAD" "")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "[ \"\$(tail -n 1 $T/root/shares.txt)\" = 'smb://jason@10.0.0.5/games/Mega%20Drive?password=Zq9%40pw%261' ]" "the share is written as one escaped line"
expect "grep -q '^# Genesis Plus GX PS5 network shares' $T/root/shares.txt" "after the comments the app wrote"
expect "grep -q '\[net\] shares.txt: saved smb://jason@10.0.0.5/games/Mega%20Drive' $T/root/logs/boot.log" "the log says what was saved"
expect "grep -q '\[net\] Connected to smb://jason@10.0.0.5/games/Mega%20Drive' $T/root/logs/boot.log" "and the share connects at once, without a restart"
expect "! grep -rqE 'Zq9|pw%26' $T/root/logs $T/out.txt" "the password is in no log and not on stdout"
nosan "$T"
# b. change one share (its note stays), test the connection, remove the other
T=$(newroot t42b)
mkdir -p "$T/share/Sub" && echo x >"$T/share/a.md"
printf '# my shares\nsmb://old/x   # my note\nnfs://nas/export/sega\n' >"$T/root/shares.txt"
PAD=$(net_pad <<STEPS
frame 40
press TRIANGLE
press UP 9
press CROSS
press CROSS
press DOWN 3
field bob
press DOWN 6
press CROSS
wait 120
press DOWN
press CROSS
wait 20
press DOWN
press CROSS
press DOWN 7
press CROSS
wait 8
press UP
press CROSS
wait 20
$net_quit
STEPS
)
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "$PAD" "")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "[ \"\$(cat $T/root/shares.txt)\" = \"\$(printf '# my shares\nsmb://bob@old/x   # my note')\" ]" "one line changed (note kept), the other was removed, the comment stays"
expect "grep -q '\[net\] test of smb://bob@old/x: Connected. The folder has 1 file and 1 folder.' $T/root/logs/boot.log" "Test connection reports what is in the folder"
expect "grep -q '\[net\] shares.txt: removed nfs://nas/export/sega' $T/root/logs/boot.log" "the removal is logged"
nosan "$T"
# c. Save with nothing filled in changes nothing
T=$(newroot t42c)
PAD=$(net_pad <<STEPS
frame 40
press TRIANGLE
press UP 9
press CROSS
press CROSS
press DOWN 10
press CROSS
wait 8
press CIRCLE
$net_quit
STEPS
)
rc=$(run "$T" "$PAD" "")
expect "[ $rc = 0 ] && ! grep -q '^smb://\|^nfs://' $T/root/shares.txt" "an empty form is not saved (and Circle on a form with no changes leaves it at once)"
nosan "$T"
fi

if want 43; then
echo "== 43. shelf tabs: Internal and Network apart, L1 / R1 between them, the last tab kept, Square on Network scans again; L2 / R2 skip 10"
# The tab bar sits at the top: the open tab's pill is the accent colour (78,62,170), the other one dark (32,30,58); (795,30) is
# inside the Internal pill and (1120,30) inside the Network pill (above their names). The share connects within a few seconds of wall time.
tab_pills() { # dump the active tab: Internal | Network
	local f=$1 on=$2
	if [ "$on" = Internal ]; then
		$CHECK "$f" 795 30 78 62 170 >/dev/null && $CHECK "$f" 1120 30 32 30 58 >/dev/null
	else
		$CHECK "$f" 795 30 32 30 58 >/dev/null && $CHECK "$f" 1120 30 78 62 170 >/dev/null
	fi
}
T=$(newroot t43)
mkdir -p "$T/share"
$ROM "$T/root/roms/Local Game (USA).md" ntsc >/dev/null
$ROM "$T/share/Net Game (USA).md" ntsc >/dev/null
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;220:$R1;222:0;300:$SQUARE;302:0;380:$L1;382:0;420:$OPTIONS;422:0;430:$CROSS;432:0" "200,260,400")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "tab_pills $T/dump/flip00200.ppm Internal" "the shelf opens on the Internal tab"
expect "tab_pills $T/dump/flip00260.ppm Network" "R1 goes to the Network tab"
expect "tab_pills $T/dump/flip00400.ppm Internal" "L1 comes back"
expect "grep -q '\[shelf\] tab Network: 1 game' $T/root/logs/boot.log" "the Network tab holds the game on the share"
expect "grep -q '\[shelf\] tab Internal: 1 game' $T/root/logs/boot.log" "and the Internal tab only the local one"
expect "grep -q '\[shelf\] network tab: scan again\$' $T/root/logs/boot.log" "Square on the Network tab scans again"
expect "[ \$(grep -c '\[games\] 2 ROM' $T/root/logs/boot.log) -ge 2 ]" "and the scan found both games again"
expect "awk '/network tab: scan again/{f=1;next} f&&/\[covers\]/{c++} f&&/\[shelf\] tab /{exit} END{exit !(f && c == 0)}' $T/root/logs/boot.log" "the same games after the scan: the covers are not loaded again"
expect "grep -q 'last_tab=0' $T/root/genplus-ps5.ini" "the tab left on is kept (Internal)"
nosan "$T"
T=$(newroot t43b)
mkdir -p "$T/share"
$ROM "$T/root/roms/Local Game (USA).md" ntsc >/dev/null
$ROM "$T/share/Net Game (USA).md" ntsc >/dev/null
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
echo "last_tab=2" >>"$T/root/genplus-ps5.ini"
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;300:$OPTIONS;302:0;310:$CROSS;312:0" "40,250")
expect "[ $rc = 0 ] && tab_pills $T/dump/flip00040.ppm Network" "with last_tab=2 and a share set up the shelf opens on Network, before the share is up"
expect "tab_pills $T/dump/flip00250.ppm Network" "and stays there when its games arrive"
expect "grep -q 'last_tab=2' $T/root/genplus-ps5.ini" "and keeps the tab on quit"
T=$(newroot t43c)
$ROM "$T/root/roms/Local Game (USA).md" ntsc >/dev/null
echo "last_tab=2" >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;60:$R1;62:0;70:$SQUARE;72:0;90:$L1;92:0;120:$OPTIONS;122:0;130:$CROSS;132:0" "40,80,110")
expect "[ $rc = 0 ] && tab_pills $T/dump/flip00040.ppm Internal" "last_tab=2 without a share set up opens on the games instead"
expect "tab_pills $T/dump/flip00080.ppm Network && grep -q '\[shelf\] tab Network: 0 game' $T/root/logs/boot.log" "R1 shows the empty Network tab"
expect "grep -q '\[shelf\] network tab: scan again\$' $T/root/logs/boot.log" "Square on it scans again, with no share to ask"
expect "tab_pills $T/dump/flip00110.ppm Internal && grep -q 'last_tab=0' $T/root/genplus-ps5.ini" "L1 goes back and the tab is kept"
nosan "$T"
T=$(newroot t43d)
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 GENPLUS_HOST_NETFS_DIR="$T/nothing" run "$T" "0:0;150:$SQUARE;152:0;330:$OPTIONS;332:0;340:$CROSS;342:0" "100")
expect "[ $rc = 0 ] && tab_pills $T/dump/flip00100.ppm Network" "a share that is down leaves a shelf with no games on the Network tab"
expect "grep -q '\[shelf\] network tab: scan again, reconnecting' $T/root/logs/boot.log" "Square connects it again"
expect "[ \$(grep -c 'The folder games is not on 10.0.0.5' $T/root/logs/boot.log) -ge 2 ]" "and says why each time"
nosan "$T"
# the system tabs (Up / Down) work inside the storage tab; L2 / R2 skip 10 games (L1 / R1 did before 2.1)
T=$(newroot t43e)
mkdir -p "$T/share"
for i in $(seq -w 1 12); do $ROM "$T/root/roms/Game $i (USA).md" ntsc >/dev/null; done
$ROM "$T/root/roms/Pocket (USA).gg" >/dev/null
$ROM "$T/share/Net Pocket (USA).gg" >/dev/null
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
# (back to the shelf from a game: the pause menu, Up twice, Cross)
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$R2;152:0;170:$CROSS;172:0;$(SEQ 230 $L3R3 $UP $UP $CROSS);320:$R1;322:0;340:$DOWN;342:0;380:$CROSS;382:0;$(QUITAT 480)" "")
expect "[ $rc = 0 ] && grep -q 'loading .*/Game 11 (USA).md' $T/root/logs/boot.log" "R2 skips 10 games (Game 01 -> Game 11)"
expect "grep -q '\[shelf\] tab Game Gear: 1 game' $T/root/logs/boot.log && grep -q 'loading /smb/10.0.0.5/games/Net Pocket (USA).gg' $T/root/logs/boot.log" "on the Network tab, Down shows its Game Gear game, which runs"
nosan "$T"
fi

# ---- the cheats (2.1): libretro .cht files, the cheat manager, the reload when the file changes -------------------------
SQUARE=8000; L1=400; R1=800
CHEATS_TEST=$PWD/build/host/cheats-test
# the pause menu's Cheat manager (Down seven times), opened at frame $1
CHEATMENU_AT() { local f=$1 i out="$1:$L3R3;$(($1 + 2)):0"; f=$((f + 10)); for i in 1 2 3 4 5 6 7; do out="$out;$f:$DOWN;$((f + 2)):0"; f=$((f + 8)); done; echo "$out;$f:$CROSS;$((f + 2)):0"; }
PRESS() { echo "$1:$2;$(($1 + 2)):0"; } # frame button
# the codes, built for an address of the test ROMs: Mega Drive Game Genie (address, value), Master System Game Genie
# (address, value, the byte it replaces); checked against the core's own decoder (cheats-test decode)
ggmd() { python3 - "$1" "$2" <<'PY'
import sys
a, d = int(sys.argv[1], 16), int(sys.argv[2], 16)
n = [(d >> 3) & 31, ((d & 7) << 2) | ((a >> 14) & 3), (a >> 9) & 31, ((a >> 20) & 15) | (((a >> 8) & 1) << 4),
     ((d >> 12) & 1) | (((a >> 16) & 15) << 1), ((d >> 15) & 1) | (((d >> 8) & 15) << 1), (((d >> 13) & 3) << 3) | ((a >> 5) & 7), a & 31]
g = "ABCDEFGHJKLMNPRSTVWXYZ0123456789"
print("".join(g[x] for x in n[:4]) + "-" + "".join(g[x] for x in n[4:]))
PY
}
ggsms() { python3 - "$1" "$2" "$3" <<'PY'
import sys
a, d, r = int(sys.argv[1], 16), int(sys.argv[2], 16), int(sys.argv[3], 16)
x = r ^ 0xBA
x = ((x << 2) | (x >> 6)) & 0xFF
print("%02X%X-%02X%X-%X0%X" % (d, (a >> 8) & 15, a & 0xFF, ((a >> 12) & 15) ^ 15, x >> 4, x & 15))
PY
}
# where a byte sequence is in a ROM (hex), plus an offset
romaddr() { python3 -c "import sys; print('%06X' % (open(sys.argv[1],'rb').read().find(bytes.fromhex(sys.argv[2])) + int(sys.argv[3])))" "$1" "$2" "$3"; }
cht() { # desc code enable, as libretro-database writes them
	printf 'cheat%d_desc = "%s"\ncheat%d_code = "%s"\ncheat%d_enable = %s\n\n' "$N" "$1" "$N" "$2" "$N" "$3"; N=$((N + 1))
}

if want 80; then
echo "== 80. cheats: the codes as the core reads them, its patches applied and taken back, .cht files, a game's file found"
OUT=$(ASAN_OPTIONS=detect_leaks=1 timeout 120 "$CHEATS_TEST" 2>&1)
expect "[ -x $CHEATS_TEST ] && echo \"\$OUT\" | grep -q ', 0 failed'" "the unit test (build/host/cheats-test): $(echo "$OUT" | tail -1) $(echo "$OUT" | grep FAIL | head -3 | tr '\n' '|')"
# the codes the next groups build, read back by the core's decoder
expect "[ \"\$($CHEATS_TEST decode md $(ggmd 000234 0000))\" = 000234:0000:00 ]" "a Mega Drive Game Genie code built here ($(ggmd 000234 0000)) is \$000234 = \$0000 to the core"
expect "[ \"\$($CHEATS_TEST decode sms $(ggsms 0013 30 03))\" = 000013:0030:03 ]" "a Master System Game Genie code built here ($(ggsms 0013 30 03)) is \$0013 = \$30 if \$03 to the core"
expect "[ \"\$($CHEATS_TEST decode md FF0001:00)\" = FF0001:0000:00 ] && [ \"\$($CHEATS_TEST decode sms 00C0-0030)\" = FF0000:0030:00 ]" "RAM codes: FF0001:00 is the byte \$00 at \$FF0001; 00C0-0030 is \$30 at \$C000"
fi

if want 81; then
echo "== 81. cheats, Mega Drive: libretro-database's folder, the cheat manager (switch, all off, all on, page), the ROM given back"
T=$(newroot t81)
$ROM "$T/root/roms/Alpha.md" ntsc >/dev/null
A=$(romaddr "$T/root/roms/Alpha.md" 323C000E 2) # move.w #\$000E,d1: the backdrop's red
DB="$T/root/cheats/Sega - Mega Drive - Genesis"
mkdir -p "$DB"
N=0
{ echo "cheats = 3"; echo; cht "Blue backdrop" "$A:0E00" false; cht "Fill in the number" "FFA3BF:??" false
  cht "Black backdrop (Game Genie)" "$(ggmd $A 0000)" false; } >"$DB/Alpha (USA).cht"
cp "$DB/Alpha (USA).cht" "$T/orig.cht"
# red; Blue on (Cross); + Black on (Down, Cross); all off (Square); all on (Triangle), R1 (to the last), Black off
P="0:0;$(CHEATMENU_AT 100);$(PRESS 180 $CROSS);$(PRESS 190 $CIRCLE);$(PRESS 200 $CIRCLE)"
P="$P;$(CHEATMENU_AT 260);$(PRESS 340 $DOWN);$(PRESS 350 $CROSS);$(PRESS 360 $CIRCLE);$(PRESS 370 $CIRCLE)"
P="$P;$(CHEATMENU_AT 430);$(PRESS 510 $SQUARE);$(PRESS 520 $CIRCLE);$(PRESS 530 $CIRCLE)"
P="$P;$(CHEATMENU_AT 590);$(PRESS 670 $TRIANGLE);$(PRESS 680 $R1);$(PRESS 690 $CROSS);$(PRESS 700 $CIRCLE);$(PRESS 710 $CIRCLE)"
rc=$(run "$T" "$P;$(QUITAT 770)" "90,175,240,410,570,750" "$T/root/roms/Alpha.md")
OWN="$T/root/cheats/MegaDrive/Alpha.cht"
expect "[ $rc = 0 ] && grep -q 'Loaded 2 cheats from .*Sega - Mega Drive - Genesis/Alpha (USA).cht (3 in the file)' $T/root/logs/boot.log" "Alpha.md finds 'Sega - Mega Drive - Genesis/Alpha (USA).cht': 2 usable cheats of 3 (FFA3BF:?? isn't a code)"
expect "$CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null" "the cheats are off: red"
expect "$CHECK $T/dump/flip00240.ppm 960 540 blue >/dev/null" "Blue backdrop switched on: the ROM patched (an Action Replay code), blue"
expect "$CHECK $T/dump/flip00410.ppm 960 540 black >/dev/null" "Black backdrop (a Game Genie code) on too: the later patch of the same word wins, black"
expect "$CHECK $T/dump/flip00570.ppm 960 540 red >/dev/null" "Square (all off): the ROM's own word is back, red"
expect "$CHECK $T/dump/flip00750.ppm 960 540 blue >/dev/null" "Triangle (all on), R1 to the last cheat, Cross: Black off again, blue"
expect "[ -f '$OWN' ] && grep -q 'cheat0_enable = true' '$OWN' && grep -q 'cheat1_code = \"FFA3BF:??\"' '$OWN' && grep -q 'cheat1_enable = false' '$OWN' && grep -q 'cheat2_enable = false' '$OWN' && grep -q '^cheats = 3' '$OWN'" "each switch saved in cheats/MegaDrive/Alpha.cht: all three cheats, the unusable one as it was"
expect "cmp -s '$DB/Alpha (USA).cht' $T/orig.cht" "libretro-database's file is left as it was"
nosan "$T"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/Alpha.md")
expect "[ $rc = 0 ] && grep -q 'Loaded 2 cheats from .*cheats/MegaDrive/Alpha.cht' $T/root/logs/boot.log && $CHECK $T/dump/flip00090.ppm 960 540 blue >/dev/null" "the next start: the game's own file, Blue backdrop on from the first frame"
nosan "$T"
fi

if want 82; then
echo "== 82. cheats, Master System and Game Gear: Game Genie ROM patches (with the byte they replace), RAM codes"
T=$(newroot t82)
$ROM "$T/root/roms/test.sms" >/dev/null
$ROM "$T/root/roms/test.gg" >/dev/null
$ROM "$T/root/roms/ramcolor.sms" cheat >/dev/null
$ROM "$T/root/roms/ramcolor.gg" cheat >/dev/null
mkdir -p "$T/root/cheats/MasterSystem" "$T/root/cheats/Sega - Game Gear"
S=$(romaddr "$T/root/roms/test.sms" 0603 1) # LD B,\$03: red
G=$(romaddr "$T/root/roms/test.gg" 060F 1) # LD B,\$0F: red
N=0; { echo "cheats = 2"; cht "Wrong reference" "$(ggsms ${S:2} 0C 55)" true; cht "Blue" "$(ggsms ${S:2} 30 03)" true; } >"$T/root/cheats/MasterSystem/test.cht"
N=0; { echo "cheats = 1"; cht "Black" "$(ggsms ${G:2} 00 0F)" true; } >"$T/root/cheats/Sega - Game Gear/test.cht"
N=0; { echo "cheats = 1"; cht "Blue (Action Replay)" "00C0-0030" true; } >"$T/root/cheats/ramcolor.cht"
for g in test.sms ramcolor.sms; do
	rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/$g")
	expect "[ $rc = 0 ] && $CHECK $T/dump/flip00090.ppm 960 540 blue >/dev/null" "Master System $g: blue ($([ $g = test.sms ] && echo 'a Game Genie ROM patch; the one whose reference byte is not there does nothing' || echo 'an Action Replay RAM code at \$C000'))"
	nosan "$T"
done
# a Game Genie code with no reference byte (6 characters): applied at once (no bank switch needed), and switched off in
# the cheat manager the ROM's own byte comes back (the core used to write 0 there: LD B,\$00, black)
NOREF=$(ggsms ${S:2} 30 03 | cut -c1-7)
N=0; { echo "cheats = 1"; cht "Blue (no reference)" "$NOREF" true; } >"$T/root/cheats/MasterSystem/test.cht"
rc=$(run "$T" "0:0;$(CHEATMENU_AT 100);$(PRESS 180 $CROSS);$(PRESS 190 $CIRCLE);$(PRESS 200 $CIRCLE);$(QUITAT 270)" "90,250" "$T/root/roms/test.sms")
expect "[ $rc = 0 ] && $CHECK $T/dump/flip00090.ppm 960 540 blue >/dev/null" "Master System test.sms: a Game Genie code with no reference byte ($NOREF) patches the ROM, blue"
expect "$CHECK $T/dump/flip00250.ppm 960 540 red >/dev/null" "... switched off in the cheat manager: the ROM's own byte is back, red (not 0: black)"
nosan "$T"
N=0; { echo "cheats = 1"; cht "Black (Fusion RAM)" "C000:00" true; } >"$T/root/cheats/ramcolor.cht"
for g in test.gg ramcolor.gg; do
	rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/$g")
	expect "[ $rc = 0 ] && $CHECK $T/dump/flip00090.ppm 960 540 black >/dev/null" "Game Gear $g: black ($([ $g = test.gg ] && echo "a Game Genie ROM patch, from 'Sega - Game Gear/'" || echo 'a RAM code at \$C000'))"
	nosan "$T"
done
fi

if want 83; then
echo "== 83. cheats on RAM: Mega Drive words and bytes written every frame; Sega CD (Work-RAM, 'Sega - Mega-CD - Sega CD/')"
T=$(newroot t83)
$ROM "$T/root/roms/ram.md" cheat >/dev/null
mkdir -p "$T/root/cheats/MegaDrive"
N=0; { echo "cheats = 1"; cht "Blue" "FF0000:0E00" true; } >"$T/root/cheats/MegaDrive/ram.cht"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/ram.md")
expect "[ $rc = 0 ] && $CHECK $T/dump/flip00090.ppm 960 540 blue >/dev/null" "FF0000:0E00: the word the game reads its colour from, blue"
nosan "$T"
# a byte: libretro-database's 2-digit Action Replay codes, and a 4-digit one with a value under \$100
for code in FF0001:00 FF0001:0000; do
	N=0; { echo "cheats = 1"; cht "Black" "$code" true; } >"$T/root/cheats/MegaDrive/ram.cht"
	rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/ram.md")
	expect "[ $rc = 0 ] && $CHECK $T/dump/flip00090.ppm 960 540 black >/dev/null" "$code: the byte at \$FF0001 (red \$000E -> \$0000), not its neighbour: black"
done
nosan "$T"
CDMK="python3 $PWD/tests/make_test_cd.py"
T=$(newroot t83cd)
mkdir -p "$T/root/bios" "$T/root/cheats/Sega - Mega-CD - Sega CD"
$ROM "$T/root/bios/bios_CD_U.bin" cdbioscheat >/dev/null
$CDMK "$T/root/roms/Test (USA).cue" --region U >/dev/null
N=0; { echo "cheats = 4"; cht "Blue" "FF0000:0E00" true; cht "PRG-RAM" "01A000:12" true; cht "ROM (Action Replay)" "100000:4E71" true
  cht "ROM (Game Genie)" "$(ggmd 100000 4E71)" true; } >"$T/root/cheats/Sega - Mega-CD - Sega CD/Test (USA).cht"
rc=$(run "$T" "0:0;$(QUITAT 200)" "90" "$T/root/roms/Test (USA).cue")
expect "[ $rc = 0 ] && grep -q 'running \"Test (USA)\" (Sega CD)' $T/root/logs/boot.log && grep -q 'Loaded 2 cheats from .*Sega - Mega-CD - Sega CD/Test (USA).cht (4 in the file)' $T/root/logs/boot.log" "a Sega CD disc finds its file in 'Sega - Mega-CD - Sega CD/' (a PRG-RAM code is usable there; codes on ROM, which the core ignores for a disc, are not)"
expect "$CHECK $T/dump/flip00090.ppm 960 540 blue >/dev/null" "Sega CD: the Work-RAM code runs, blue"
nosan "$T"
fi

if want 84; then
echo "== 84. cheats follow their file (2.7): codes added while the game runs or the cheat manager is open apply at once"
# the game runs paced (GENPLUS_HOST_REALTIME) while this script writes the .cht as an FTP upload would (all of it at once)
T=$(newroot t84)
$ROM "$T/root/roms/live.md" cheat >/dev/null
mkdir -p "$T/root/cheats/MegaDrive"
CHT=$T/root/cheats/MegaDrive/live.cht
putcht() { cat >"$T/new.cht" && mv "$T/new.cht" "$CHT"; }
waitlog() { for i in $(seq 1 300); do grep -q "$1" "$T/root/logs/boot.log" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
( GENPLUS_HOST_REALTIME=1 MAXFLIPS=2000 run "$T" "0:0;$(QUITAT 1500)" "1480" "$T/root/roms/live.md" >"$T/rc.txt" ) &
GAME=$!
waitlog '\[emu\] frame'
expect "grep -q '\[cheats\] no .cht for live' $T/root/logs/boot.log" "the game started with no cheat file"
N=0; { echo "cheats = 1"; cht "Blue" "FF0000:0E00" true; } | putcht
waitlog 'reloaded: 1 cheats'
expect "grep -q 'reloaded: 1 cheats from live.cht' $T/root/logs/boot.log" "a cheat file that appeared while the game runs was loaded"
N=0; { echo "cheats = 2"; cht "Blue" "FF0000:0E00" true; cht "Black" "FF0000:00" false; } | putcht
waitlog 'reloaded: 2 cheats'
expect "grep -q 'reloaded: 2 cheats from live.cht' $T/root/logs/boot.log" "a cheat added to the file was loaded"
echo "this is not a cheat file" | putcht
waitlog 'has no usable cheat'
expect "grep -q 'live.cht has no usable cheat: the 2 that run stay' $T/root/logs/boot.log" "a file with no usable cheat leaves the running cheats alone"
N=0; { echo "cheats = 3"; cht "Blue" "FF0000:0E00" false; cht "Black" "FF0000:00" true; cht "Extra" "FF0100:0001" true; } | putcht
waitlog 'reloaded: 3 cheats'
expect "grep -q 'reloaded: 3 cheats from live.cht' $T/root/logs/boot.log" "and the file written next is loaded too"
wait $GAME
rc=$(cat "$T/rc.txt")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "$CHECK $T/dump/flip01480.ppm 960 540 black >/dev/null" "the last file's cheats run: Blue off, Black on (black)"
expect "grep -q 'cheat2_desc = \"Extra\"' $CHT && ! grep -q 'saved' <(grep '\[cheats\]' $T/root/logs/boot.log)" "the file is left as written (closing the game writes nothing over it)"
nosan "$T"
# the cheat manager open, empty: libretro-database's file copied meanwhile shows up in it; Cross switches its cheat on
T=$(newroot t84b)
$ROM "$T/root/roms/live2.md" cheat >/dev/null
mkdir -p "$T/root/cheats/Sega - Mega Drive - Genesis"
P="0:0;$(CHEATMENU_AT 60);$(PRESS 700 $CROSS);$(PRESS 710 $CIRCLE);$(PRESS 720 $CIRCLE)"
( GENPLUS_HOST_REALTIME=1 MAXFLIPS=2000 run "$T" "$P;$(QUITAT 800)" "780" "$T/root/roms/live2.md" >"$T/rc.txt" ) &
GAME=$!
waitlog '\[emu\] frame'
sleep 3 # the cheat manager is open (frame 130 on), showing "No cheats found"
N=0; { echo "cheats = 1"; cht "Blue" "FF0000:0E00" false; } >"$T/new.cht"
mv "$T/new.cht" "$T/root/cheats/Sega - Mega Drive - Genesis/Live2 (USA).cht"
wait $GAME
rc=$(cat "$T/rc.txt")
expect "[ $rc = 0 ] && grep -q 'reloaded: 1 cheats from Live2 (USA).cht' $T/root/logs/boot.log" "the file copied while the cheat manager is open is listed in it"
expect "$CHECK $T/dump/flip00780.ppm 960 540 blue >/dev/null && grep -q 'cheat0_enable = true' '$T/root/cheats/MegaDrive/live2.cht'" "Cross switched its cheat on (blue), saved in cheats/MegaDrive/live2.cht"
nosan "$T"
fi

if want 85; then
echo "== 85. the cheat manager's empty screen in every language"
for L in 1 2 3 4; do
	T=$(newroot t85_$L)
	echo "language=$L" >>"$T/root/genplus-ps5.ini"
	$ROM "$T/root/roms/test.md" ntsc >/dev/null
	rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "0:0;$(CHEATMENU_AT 60);$(PRESS 150 $CIRCLE);$(PRESS 160 $CIRCLE);$(QUITAT 180)" "140" "$T/root/roms/test.md")
	expect "[ $rc = 0 ] && [ -f $T/dump/flip00140.ppm ] && ! grep -q -e 'cheat' -e 'Cheat' -e '\.cht' -e 'Back' -e 'FTP' $T/missing.txt" "language $L: the empty cheat manager is translated ($(grep -i -e cheat -e cht -e Back $T/missing.txt | head -3 | tr '\n' '|'))"
	nosan "$T"
done
fi

# ---------------- 2.1: borders around the picture and more covers (Snes9x PS5 2.7's, pull request #3 by thatboialex) ----------------
BORDERCHK="python3 $PWD/tests/check_border.py"
mkborder() { # file [x0 y0 x1 y1]: a 1920x1080 blue border with a clear window (261,21 1398x1038 unless given)
	mkdir -p "$(dirname "$1")"
	python3 -c "
import sys
from PIL import Image
im = Image.new('RGBA', (1920, 1080), (0, 0, 255, 255))
im.paste((0, 0, 0, 0), tuple(int(v) for v in sys.argv[2:6]))
im.save(sys.argv[1])" "$1" ${2:-261} ${3:-21} ${4:-1659} ${5:-1059}
}

if want 60; then
echo "== 60. unit tests: the cover and border matcher, the border pack, the border in the renderer (CPU and GPU surface), the helper's two download lanes, the 7z reader"
for t in titlematch-test border-pack-test border-render-test download-worker-test 7z-test; do
	if [ ! -x build/host/$t ]; then bad "$t is built (make unit-tests)"; continue; fi
	ASAN_OPTIONS=detect_leaks=1 timeout 600 build/host/$t >$WORK/$t.txt 2>&1
	rc=$?
	expect "[ $rc = 0 ] && ! grep -q 'runtime error\|AddressSanitizer\|^ *FAIL' $WORK/$t.txt" "$t: $(grep -E 'checks,|all checks|^passed [0-9]+, failed' $WORK/$t.txt | tail -1)"
done
fi

if want 61; then
echo "== 61. border packs: a game finds its border (own file name, the cover matcher), its system's default.png, default.png, the built-in frame"
T=$(newroot t61)
B=$T/root/borders
$ROM "$T/root/roms/test.md" ntsc >/dev/null
$ROM "$T/root/roms/Langrisser 2 English.md" ntsc >/dev/null
$ROM "$T/root/roms/Unknown Game.md" ntsc >/dev/null
bordercase() { run "$T" "0:0;$(QUITAT 60)" "" "$T/root/roms/$1"; }
rc=$(bordercase "test.md")
expect "[ $rc = 0 ] && ! grep -q '\[border\]' $T/root/logs/boot.log" "Border Off (the default): the pack is not read, nothing is logged"
echo "border=1" >>"$T/root/genplus-ps5.ini"
echo "border_download=0" >>"$T/root/genplus-ps5.ini"
mkborder "$B/MegaDrive/Langrisser II (Japan).png" 300 60 1600 1020
rc=$(bordercase "Langrisser 2 English.md")
expect "[ $rc = 0 ] && grep -q '\[border\] Langrisser 2 English -> MegaDrive/Langrisser II (Japan).png (matched): window' $T/root/logs/boot.log" "a translation, named its own way, finds the Japanese game's border through the cover matcher"
rc=$(bordercase "Unknown Game.md")
expect "[ $rc = 0 ] && grep -q '\[border\] Unknown Game -> built-in (built-in): window' $T/root/logs/boot.log" "a game with no border and no default.png: the frame built into the app"
mkborder "$B/default.png" 200 40 1700 1040
rc=$(bordercase "Unknown Game.md")
expect "grep -q '\[border\] Unknown Game -> default.png (default.png)' $T/root/logs/boot.log" "then default.png"
mkborder "$B/MegaDrive/default.png"
rc=$(bordercase "Unknown Game.md")
expect "grep -q '\[border\] Unknown Game -> MegaDrive/default.png (system default.png)' $T/root/logs/boot.log" "then the system's own MegaDrive/default.png"
mkborder "$B/MegaDrive/test.png"
echo "window=100,100,900,600" >"$B/MegaDrive/test.ini"
rc=$(bordercase "test.md")
expect "grep -q '\[border\] test -> MegaDrive/test.png (own file): window' $T/root/logs/boot.log" "MegaDrive/<ROM name>.png wins, and its .ini gives the window"
echo "off=1" >"$B/MegaDrive/test.ini"
rc=$(bordercase "test.md")
expect "grep -q '\[border\] test: none, an .ini says off=1' $T/root/logs/boot.log" "off=1 in the .ini: no border for that game"
rm "$B/MegaDrive/test.ini"
echo "garbage" >"$B/MegaDrive/test.png"
rc=$(bordercase "test.md")
expect "grep -q '\[border\] MegaDrive/test.png: not a PNG' $T/root/logs/boot.log && grep -q 'test -> MegaDrive/default.png' $T/root/logs/boot.log" "a broken file is logged and skipped"
sed -i 's/^border=1/border=2/' "$T/root/genplus-ps5.ini"
rc=$(bordercase "Langrisser 2 English.md")
expect "grep -q '\[border\] Langrisser 2 English -> MegaDrive/default.png (system default.png)' $T/root/logs/boot.log" "Default frame: the game's own border is not looked for"
nosan "$T"
# a Game Gear game in a zip on a share: the border is picked before the game runs, by the system the loader found inside the zip
# (the zip is not opened again for it), and nothing is read from the share for it while the game runs
T=$(newroot t61z)
mkdir -p "$T/share/misc"
$ROM "$T/gg.gg" >/dev/null
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.write(sys.argv[2],'Pocket.gg'); z.close()" "$T/share/misc/pocket.zip" "$T/gg.gg"
mkborder "$T/root/borders/GameGear/pocket.png" 274 0 1646 1080
mkborder "$T/root/borders/MegaDrive/pocket.png"
printf 'border=1\nborder_download=0\n' >>"$T/root/genplus-ps5.ini"
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$CROSS;152:0;$(QUITAT 300)" "")
expect "[ $rc = 0 ] && grep -q 'loading /smb/10.0.0.5/games/misc/pocket.zip' $T/root/logs/boot.log && grep -q '\[border\] pocket -> GameGear/pocket.png (own file): window [0-9]*,0 [0-9]*x1080' $T/root/logs/boot.log" "a Game Gear zip on a share gets its GameGear border (the loader's system), not the Mega Drive one"
expect "! grep -q 'in realtime' $T/root/logs/boot.log && [ \$(grep -n 'border\] pocket ->' $T/root/logs/boot.log | head -1 | cut -d: -f1) -lt \$(grep -n 'running \"' $T/root/logs/boot.log | head -1 | cut -d: -f1) ]" "it is picked before the game runs, and nothing waits for the share while it runs"
nosan "$T"
fi

if want 62; then
echo "== 62. borders drawn: Off changes nothing; Auto draws the game's border (CPU and GPU, with shaders); the pause menu darkens both; the window follows the picture; the Border row"
# a. Off: black around the picture whatever is in borders/
T=$(newroot t62a)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkborder "$T/root/borders/MegaDrive/test.png"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && $RECT $T/dump/flip00090.ppm $T/root/logs/boot.log red >/dev/null && ! grep -q '\[border\]' $T/root/logs/boot.log" "Border Off: the picture with black around it, as before"
# b. Auto: the border around the picture, the picture fills the window fitted to its shape; the pause menu darkens both; Resume
T=$(newroot t62b)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkborder "$T/root/borders/MegaDrive/test.png"
echo "border=1" >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;60:$L3R3;65:0;100:$CIRCLE;102:0;$(QUITAT 160)" "50,90,130" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && $BORDERCHK $T/dump/flip00050.ppm $T/root/logs/boot.log blue red fills >/dev/null" "Border Auto: the game's border around the window, the picture filling it"
expect "$CHECK $T/dump/flip00090.ppm 100 540 0 0 63 >/dev/null && $CHECK $T/dump/flip00090.ppm 300 540 63 0 0 12 >/dev/null" "the pause menu darkens the border and the picture together"
expect "$BORDERCHK $T/dump/flip00130.ppm $T/root/logs/boot.log blue red fills >/dev/null" "Resume: the border and the picture are back"
nosan "$T"
# c. Default frame: the built-in one, even with a border of the game's own
def_frame=$(python3 -c "
from PIL import Image
r, g, b, a = Image.open('frontend/assets/borders/default.png').convert('RGBA').getpixel((30, 540))
print(r * a // 255, g * a // 255, b * a // 255)")
T=$(newroot t62c)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkborder "$T/root/borders/MegaDrive/test.png"
echo "border=2" >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && $CHECK $T/dump/flip00090.ppm 30 540 $def_frame 3 >/dev/null && $CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null && grep -q 'built-in (built-in)' $T/root/logs/boot.log" "border=2: the built-in frame around the picture"
# d. the window follows the Screen size: Integer scale cuts it to 4x the 224-line picture (896 lines); Stretch makes it 16:9 (the
# border is picked for the core's 192-line size at load and refitted to the first frame's 224 lines)
for mode in "1 896" "2 963"; do
	set -- $mode
	T=$(newroot t62d$1)
	$ROM "$T/root/roms/test.md" ntsc >/dev/null
	mkborder "$T/root/borders/MegaDrive/test.png"
	printf 'border=1\nscale=%s\n' "$1" >>"$T/root/genplus-ps5.ini"
	rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/test.md")
	expect "[ $rc = 0 ] && grep -Eq '\[border\] (test -> MegaDrive/test.png \(own file\)|MegaDrive/test.png refitted): window [0-9]*,[0-9]* [0-9]*x$2' $T/root/logs/boot.log && $BORDERCHK $T/dump/flip00090.ppm $T/root/logs/boot.log blue red fills >/dev/null" "scale=$1: the window is $2 lines tall and the picture fills it"
done
# e. a Game Gear game in a Game Gear bezel (The Bezel Project's window: 274,0 1372x1080): the handheld's 4:3 picture, full height
T=$(newroot t62e)
$ROM "$T/root/roms/handheld.gg" >/dev/null
mkborder "$T/root/borders/GameGear/handheld.png" 274 0 1646 1080
echo "border=1" >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/handheld.gg")
expect "[ $rc = 0 ] && grep -q '\[border\] handheld -> GameGear/handheld.png (own file): window [0-9]*,0 [0-9]*x1080' $T/root/logs/boot.log && $BORDERCHK $T/dump/flip00090.ppm $T/root/logs/boot.log blue red fills >/dev/null" "Game Gear: its border's window is the handheld's screen, fitted to its picture, which fills it"
nosan "$T"
# f. the Border row: Settings from the shelf (Shader, Screen size, Aspect ratio, Border: Down three times), Right twice
T=$(newroot t62f)
$ROM "$T/root/roms/Alpha (USA).md" ntsc >/dev/null
rc=$(run "$T" "0:0;30:$TRIANGLE;32:0;40:$DOWN;42:0;46:$DOWN;48:0;52:$DOWN;54:0;58:$RIGHT;60:0;64:$RIGHT;66:0;72:$CIRCLE;74:0;82:$OPTIONS;84:0;92:$CROSS;94:0" "")
expect "[ $rc = 0 ] && grep -q '^border=2$' $T/root/genplus-ps5.ini" "Settings > Border: Right twice is Default frame (border=2)"
# g. the pause menu's Settings (Down five times), Border (Down three), Right: Auto at once, without restarting the game
T=$(newroot t62g)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkborder "$T/root/borders/MegaDrive/test.png"
pad="0:0;60:$L3R3;65:0"; t=80
for i in 1 2 3 4 5; do pad="$pad;$t:$DOWN;$((t + 2)):0"; t=$((t + 6)); done
pad="$pad;$t:$CROSS;$((t + 2)):0"; t=$((t + 10))
for i in 1 2 3; do pad="$pad;$t:$DOWN;$((t + 2)):0"; t=$((t + 6)); done
pad="$pad;$t:$RIGHT;$((t + 1)):0;$((t + 10)):$CIRCLE;$((t + 12)):0;$((t + 20)):$CIRCLE;$((t + 22)):0"
rc=$(run "$T" "$pad;$(QUITAT $((t + 90)))" "50,$((t + 70))" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q '^border=1$' $T/root/genplus-ps5.ini" "the pause menu's Settings > Border sets Auto (border=1, saved)"
expect "$CHECK $T/dump/flip00050.ppm 100 540 0 0 0 >/dev/null" "before: no border"
expect "$BORDERCHK $T/dump/flip$(printf %05d $((t + 70))).ppm $T/root/logs/boot.log blue red fills >/dev/null" "after Resume the game's border is there, without restarting the game"
nosan "$T"
# i. the pause menu's Settings, Screen size (Down once), Right: Integer scale. The picture's new shape refits the border chosen
# at load (from its decoded copy): it is not picked again
T=$(newroot t62i)
$ROM "$T/root/roms/test.md" ntsc >/dev/null
mkborder "$T/root/borders/MegaDrive/test.png"
echo "border=1" >>"$T/root/genplus-ps5.ini"
pad="0:0;60:$L3R3;65:0"; t=80
for i in 1 2 3 4 5; do pad="$pad;$t:$DOWN;$((t + 2)):0"; t=$((t + 6)); done
pad="$pad;$t:$CROSS;$((t + 2)):0;$((t + 10)):$DOWN;$((t + 12)):0"; t=$((t + 20))
pad="$pad;$t:$RIGHT;$((t + 1)):0;$((t + 10)):$CIRCLE;$((t + 12)):0;$((t + 20)):$CIRCLE;$((t + 22)):0"
rc=$(run "$T" "$pad;$(QUITAT $((t + 90)))" "50,$((t + 70))" "$T/root/roms/test.md")
expect "[ $rc = 0 ] && grep -q '^scale=1$' $T/root/genplus-ps5.ini" "the pause menu's Settings > Screen size sets Integer scale"
expect "[ \$(grep -c '\[border\] test -> MegaDrive/test.png (own file)' $T/root/logs/boot.log) = 1 ] && grep -q '\[border\] MegaDrive/test.png refitted: window [0-9]*,[0-9]* [0-9]*x896' $T/root/logs/boot.log" "the border is picked once; the new shape refits it (4x the 224 lines)"
expect "$BORDERCHK $T/dump/flip$(printf %05d $((t + 70))).ppm $T/root/logs/boot.log blue red fills >/dev/null" "after Resume the picture fills the refitted window"
nosan "$T"
# h. the GPU renderer (lavapipe): the border on the surface over the GPU's picture, plain and through a GPU shader
for s in 0 1; do
	T=$(newroot t62h$s)
	$ROM "$T/root/roms/test.md" ntsc >/dev/null
	mkborder "$T/root/borders/MegaDrive/test.png"
	printf 'border=1\nshader=%s\n' $s >>"$T/root/genplus-ps5.ini"
	rc=$(GENPLUS_HOST_GPU_SYNC_BUILD=1 GENPLUS_HOST_GPU=1 run "$T" "0:0;$(QUITAT 60)" "50,66" "$T/root/roms/test.md")
	if [ $s = 0 ]; then pic=red; else pic=other; fi
	expect "[ $rc = 0 ] && grep -q 'renderer: GPU' $T/root/logs/boot.log && $CHECK $T/dump/flip00050.ppm 100 540 blue >/dev/null && python3 -c \"import sys; d=open('$T/dump/flip00050.ppm','rb').read().split(b'\\n',3); w=int(d[1].split()[0]); p=d[3]; sys.exit(0 if max(p[(y*w+960)*3] for y in range(440,640)) > 60 else 1)\"" "GPU, shader=$s: the border around the window, the game in it"
	expect "$CHECK $T/dump/flip00066.ppm 100 540 0 0 63 >/dev/null" "GPU, shader=$s: the pause menu darkens the border too"
	nosan "$T"
done
fi

if want 63; then
echo "== 63. border downloads: Auto asks the helper for the game's border, it lands in borders/<system> and goes up while the game runs; Settings, Download all borders"
stop_helpers
T=$(newroot t63a)
SRV=$T/srv/GameBezels
mkborder "$SRV/Sonic The Hedgehog 2 (World).png"
$ROM "$T/root/roms/Sonic the Hedgehog 2.md" ntsc >/dev/null
echo "border=1" >>"$T/root/genplus-ps5.ini"
PORT=18163
SERVER_DELAY=1 python3 tests/https_server.py "$T/srv" $PORT >/dev/null 2>&1 &
SRVPID=$!
GENPLUS_PS5_ROOT=$T/root ASAN_OPTIONS=detect_leaks=0 timeout 120 "$HELPER" >"$T/helper.txt" 2>&1 &
waitfor "$T/root/logs/helper.log" "listening" || sleep 1
export GENPLUS_BORDER_URL="http://127.0.0.1:$PORT/GameBezels/"
rc=$(OFFLINE= GENPLUS_HOST_REALTIME=1 run "$T" "0:0;$(QUITAT 400)" "30,380" "$T/root/roms/Sonic the Hedgehog 2.md")
unset GENPLUS_BORDER_URL
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q '\[border\] Sonic the Hedgehog 2: asking the helper for MegaDrive/Sonic The Hedgehog 2 (World).png' $T/root/logs/boot.log" "Auto, no border in the pack: the app asks the helper for The Bezel Project's name for the game"
expect "grep -q '\[borders\] MegaDrive/Sonic The Hedgehog 2 (World).png -> 200' $T/root/logs/helper.log && cmp -s '$T/root/borders/MegaDrive/Sonic The Hedgehog 2 (World).png' '$SRV/Sonic The Hedgehog 2 (World).png'" "the helper downloaded it into borders/MegaDrive/"
expect "$CHECK $T/dump/flip00030.ppm 30 540 $def_frame 3 >/dev/null" "the game started with the built-in frame"
expect "grep -q '\[border\] Sonic the Hedgehog 2 -> MegaDrive/Sonic The Hedgehog 2 (World).png (downloaded): window' $T/root/logs/boot.log && $BORDERCHK $T/dump/flip00380.ppm $T/root/logs/boot.log blue red fills >/dev/null" "the downloaded border goes up while the game runs"
expect "grep -q '^0 1 idle' $T/root/borders/progress.txt" "borders/progress.txt: nothing left, 1 fetched"
nosan "$T"
kill $SRVPID 2>/dev/null
stop_helpers
rm -f "$T/root/borders/priority.txt"
rc=$(run "$T" "0:0;$(QUITAT 60)" "" "$T/root/roms/Sonic the Hedgehog 2.md")
expect "[ $rc = 0 ] && grep -q '\[border\] Sonic the Hedgehog 2 -> MegaDrive/Sonic The Hedgehog 2 (World).png (matched)' $T/root/logs/boot.log && ! grep -q 'asking the helper' $T/root/logs/boot.log" "the next start finds the downloaded border in the pack and asks for nothing"
# border_download=0: Auto never asks
T=$(newroot t63b)
$ROM "$T/root/roms/Sonic the Hedgehog 2.md" ntsc >/dev/null
printf 'border=1\nborder_download=0\n' >>"$T/root/genplus-ps5.ini"
rc=$(run "$T" "0:0;$(QUITAT 60)" "" "$T/root/roms/Sonic the Hedgehog 2.md")
expect "[ $rc = 0 ] && ! grep -q 'asking the helper' $T/root/logs/boot.log && [ ! -e $T/root/borders/priority.txt ] && grep -q '^border_download=0$' $T/root/genplus-ps5.ini" "border_download=0: the helper is not asked (and the setting is kept)"
# Settings > Download all borders (LIBRARY, below Download covers: Up eight times from the top wraps to it), in Spanish: two ROMs of one
# game, a Japanese translation, a Game Gear game and one without a border
T=$(newroot t63c)
$ROM "$T/root/roms/Sonic The Hedgehog 2 (World).md" ntsc >/dev/null
$ROM "$T/root/roms/Sonic the Hedgehog 2.md" ntsc >/dev/null
$ROM "$T/root/roms/Langrisser 2 English.md" ntsc >/dev/null
$ROM "$T/root/roms/Sonic The Hedgehog (Japan, USA) (En).gg" >/dev/null
$ROM "$T/root/roms/Totally Unknown Homebrew.md" ntsc >/dev/null
echo "language=1" >>"$T/root/genplus-ps5.ini"
pad="0:0;30:$TRIANGLE;32:0"; t=40
for i in 1 2 3 4 5 6 7 8; do pad="$pad;$t:$UP;$((t + 2)):0"; t=$((t + 6)); done
export GENPLUS_BORDER_URL="http://127.0.0.1:$PORT/GameBezels/"
rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "$pad;$t:$CROSS;$((t + 2)):0;$((t + 30)):$CIRCLE;$((t + 32)):0;$((t + 40)):$OPTIONS;$((t + 42)):0;$((t + 50)):$CROSS;$((t + 52)):0" "")
unset GENPLUS_BORDER_URL
expect "[ $rc = 0 ] && grep -q '\[border\] user asked for the borders of the library: 3 to download' $T/root/logs/boot.log" "Download all borders: three pictures (two ROMs share one, the translation and the Game Gear game have their own, the homebrew none)"
expect "[ \$(wc -l <$T/root/borders/wanted.txt) = 3 ] && grep -q '^MegaDrive/Sonic The Hedgehog 2 (World).png.http://127.0.0.1:$PORT/GameBezels/Sonic%20The%20Hedgehog%202%20%28World%29.png\$' $T/root/borders/wanted.txt && grep -q '^MegaDrive/Langrisser II (Japan).png' $T/root/borders/wanted.txt && grep -q '^GameGear/Sonic The Hedgehog (Japan, USA) (En).png' $T/root/borders/wanted.txt" "borders/wanted.txt lists them for the helper, each in its system's folder"
expect "! grep -q 'border\|Border\|queued\|fetch' $T/missing.txt" "the rows and their values are translated ($(head -c 200 $T/missing.txt | tr '\n' '|'))"
nosan "$T"
fi

if want 64; then
echo "== 64. more covers: renamed and translated ROMs, a dump No-Intro lacks (its CRC), a ROM header's title, an online database's art"
stop_helpers # the app downloads them itself here (no helper: as in group 10)
T=$(newroot t64)
MDREPO=Sega_-_Mega_Drive_-_Genesis; GGREPO=Sega_-_Game_Gear
mkdir -p "$T/srv/$MDREPO/Named_Boxarts" "$T/srv/$GGREPO/Named_Boxarts" "$T/srv/db"
python3 - "$T/srv" <<'PY'
import sys
from PIL import Image
srv = sys.argv[1]
for name, colour in (("Langrisser II (Japan)", (255, 0, 0)), ("Advanced Busterhawk Gleylancer (Japan)", (0, 255, 0)), ("Bare Knuckle II - Shitou e no Requiem ~ Streets of Rage II (Japan, Europe)", (0, 0, 255)), ("Bare Knuckle II - Shitou e no Requiem ~ Streets of Rage II (Japan, Europe) (En,Ja)", (0, 0, 255))):
    Image.new('RGB', (512, 357), colour).save('%s/Sega_-_Mega_Drive_-_Genesis/Named_Boxarts/%s.png' % (srv, name))
Image.new('RGB', (512, 357), (255, 255, 0)).save(srv + '/Sega_-_Game_Gear/Named_Boxarts/Phantasy Star Gaiden (Japan).png')
Image.new('RGB', (512, 357), (255, 0, 255)).save(srv + '/db/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', format='PNG')
PY
mkdir -p "$T/root/roms"
$ROM "$T/root/roms/Langrisser 2 (English).md" ntsc >/dev/null
$ROM "$T/root/roms/glancer-eng.md" ntsc >/dev/null
python3 tests/forge_crc.py "$T/root/roms/glancer-eng.md" $(grep -P "^md\t[0-9A-F]{8}\tAdvanced Busterhawk Gley Lancer \(Japan\)\[tr en" frontend/data/extra-crc.tsv | head -1 | cut -f2) >/dev/null
$ROM "$T/root/roms/psg.gg" >/dev/null
python3 tests/forge_crc.py "$T/root/roms/psg.gg" 1667748B >/dev/null
# a ROM whose file name and CRC say nothing: the title in its header (domestic, Japan)
$ROM "$T/root/roms/mystery.md" ntsc >/dev/null
python3 - "$T/root/roms/mystery.md" <<'PY'
import sys
p = sys.argv[1]; d = bytearray(open(p, 'rb').read())
def put(at, s): d[at:at + len(s)] = s.encode()
put(0x100, 'SEGA MEGA DRIVE '); put(0x120, 'BARE KNUCKLE II'.ljust(48)); put(0x150, 'STREETS OF RAGE II'.ljust(48)); put(0x1F0, 'J  ')
open(p, 'wb').write(d)
PY
$ROM "$T/root/roms/My Homebrew Thing.md" ntsc >/dev/null
printf '# test table\nmd\tMy Homebrew Thing\thAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\t00000000\n' >"$T/dbart.tsv"
PORT=18164
(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
sleep 1
rc=$(OFFLINE= COVER_URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png" GENPLUS_HOST_DBART=$T/dbart.tsv \
	GENPLUS_DBART_HASHEOUS="http://127.0.0.1:$PORT/db/" GENPLUS_HOST_REALTIME=1 run "$T" "0:0;300:$OPTIONS;302:0;310:$CROSS;312:0" "")
kill $SRVPID 2>/dev/null
C=$T/root/covers
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "cmp -s '$C/MegaDrive/Langrisser II (Japan).png' '$T/srv/$MDREPO/Named_Boxarts/Langrisser II (Japan).png'" "a translation named its own way gets the Japanese game's cover"
expect "grep -q 'glancer-eng.md \[md\] -> \"\" (dump: Advanced Busterhawk Gley Lancer' $T/root/logs/boot.log && [ -f '$C/MegaDrive/Advanced Busterhawk Gleylancer (Japan).png' ]" "a dump No-Intro lacks: the extra table names its CRC, and the cover follows"
expect "[ -f '$C/GameGear/Phantasy Star Gaiden (Japan).png' ]" "a Game Gear translation by its CRC: the Game Gear cover"
expect "grep -q 'mystery.md \[md\] -> \"\" (header: BARE KNUCKLE II)' $T/root/logs/boot.log && ls '$C/MegaDrive/Bare Knuckle II - Shitou e no Requiem ~ Streets of Rage II (Japan, Europe)'*.png >/dev/null 2>&1" "a ROM nothing names: its header's title finds the cover"
expect "grep -q 'a database has art for My Homebrew Thing' $T/root/logs/boot.log && cmp -s '$C/MegaDrive/My Homebrew Thing.png' '$T/srv/db/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'" "a game libretro-thumbnails lacks: the online database's art, after libretro's 404"
nosan "$T"
fi

if want 44; then
echo "== 44. 2.2: games inside a .7z (tests/7z/, tests/make_7z_fixtures.py): named, covered, loaded and run like a zip; a disc, broken, encrypted, too big; on a share"
Z=$PWD/tests/7z
# a. the same ROM (the test ROM with Streets of Rage 2 (USA)'s CRC) in a zip and in a 7z, each alone on a shelf: the same name by
# the CRC the archive stores, the same cover downloaded
MDREPO=Sega_-_Mega_Drive_-_Genesis
SRV=$WORK/t44srv
rm -rf "$SRV" && mkdir -p "$SRV/$MDREPO/Named_Boxarts"
python3 -c "from PIL import Image; import sys; Image.new('RGB', (512, 357), (0, 255, 0)).save(sys.argv[1])" "$SRV/$MDREPO/Named_Boxarts/Streets of Rage 2 (USA).png"
PORT=18144
(cd "$SRV" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SRVPID=$!
sleep 1
TZ_=$(newroot t44zip)
$ROM "$TZ_/mystery.md" ntsc >/dev/null
python3 tests/forge_crc.py "$TZ_/mystery.md" E01FA526 >/dev/null
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w',zipfile.ZIP_DEFLATED); z.write(sys.argv[2],'mystery.md'); z.close()" "$TZ_/root/roms/twin.zip" "$TZ_/mystery.md"
rc=$(OFFLINE= COVER_URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png" GENPLUS_HOST_REALTIME=1 MAXFLIPS=300 run "$TZ_" "0:0" "")
T=$(newroot t44)
mkdir -p "$T/root/roms/MegaDrive"
cp "$Z/mystery.7z" "$T/root/roms/twin.7z"
cp "$Z/copier.7z" "$Z/several.7z" "$Z/disc.7z" "$Z/encrypted.7z" "$T/root/roms/"
cp "$Z/truncated.7z" "$T/root/roms/broken.7z"
cp "$Z/bzip2.7z" "$T/root/roms/MegaDrive/Packed Oddly.7z"
rc=$(OFFLINE= COVER_URL="http://127.0.0.1:$PORT/\${repo}/Named_Boxarts/\${name}.png" GENPLUS_HOST_REALTIME=1 MAXFLIPS=300 run "$T" "0:0" "")
kill $SRVPID 2>/dev/null
expect "grep -q 'roms/twin.zip \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $TZ_/root/logs/boot.log && grep -q 'roms/twin.7z \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log" "the 7z is named by the CRC it stores, as its zip twin"
expect "[ -f '$T/root/covers/MegaDrive/Streets of Rage 2 (USA).png' ] && cmp -s '$T/root/covers/MegaDrive/Streets of Rage 2 (USA).png' '$TZ_/root/covers/MegaDrive/Streets of Rage 2 (USA).png'" "and gets the same cover"
expect "grep -q 'roms/copier.7z \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log" "a ROM with a copier header: unpacked, named by its body's CRC"
expect "grep -q 'roms/several.7z \[gg\]' $T/root/logs/boot.log" "several ROMs in one 7z: the first one (Pocket.gg) is the game"
expect "! grep -q 'roms/disc.7z \[' $T/root/logs/boot.log && grep -q 'disc.7z: a disc image inside a 7z' $T/root/logs/boot.log" "a 7z holding a Sega CD disc is not listed"
expect "! grep -q 'roms/broken.7z \[' $T/root/logs/boot.log && grep -q 'broken.7z: 7z damaged' $T/root/logs/boot.log" "a broken 7z is not listed (as a broken zip)"
expect "grep -q 'roms/encrypted.7z \[md\]' $T/root/logs/boot.log && grep -q 'Packed Oddly.7z \[md\]' $T/root/logs/boot.log" "an encrypted 7z and one packed with BZip2 are listed (their lists are readable): starting them says why not"
expect "grep -q '^sys:.*/roms/twin.7z	[0-9]*	[0-9]*	0$' $T/root/covers/crc-cache.txt && grep -q '^sys:.*/roms/disc.7z	[0-9]*	[0-9]*	none$' $T/root/covers/crc-cache.txt" "each 7z's system is remembered (a disc's as none)"
expect "[ \$(grep -c '[0-9]\] \[games\] .*7z' $T/root/logs/boot.log) -ge 1 ]" "logged"
nosan "$T"
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=200 run "$T" "0:0" "")
expect "grep -q 'roms/twin.7z \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log && ! grep -q '7z damaged\|disc image inside' $T/root/logs/boot.log" "the next start: everything from the cache, no 7z opened again"
nosan "$T"
# b. a game from a 7z runs, and its picture is the zip's
T=$(newroot t44run)
$ROM "$T/game.md" ntsc >/dev/null
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w',zipfile.ZIP_DEFLATED); z.write(sys.argv[2],'game.md'); z.close()" "$T/root/roms/game.zip" "$T/game.md"
cp "$Z/game.7z" "$T/root/roms/game.7z"
rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "90,130" "$T/root/roms/game.zip")
mv "$T/dump/flip00090.ppm" "$T/zip90.ppm"; mv "$T/dump/flip00130.ppm" "$T/zip130.ppm"
rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "90,130" "$T/root/roms/game.7z")
expect "[ $rc = 0 ] && grep -q 'loading .*game.7z -> game.md' $T/root/logs/boot.log && grep -q 'running \"game\" (Mega Drive)' $T/root/logs/boot.log" "the game inside the 7z is loaded and runs"
expect "$CHECK $T/dump/flip00090.ppm 960 540 red >/dev/null && $CHECK $T/dump/flip00130.ppm 960 540 green >/dev/null" "red, Cross -> green"
expect "cmp -s $T/dump/flip00090.ppm $T/zip90.ppm && cmp -s $T/dump/flip00130.ppm $T/zip130.ppm" "the same pictures as from the zip"
nosan "$T"
# c. its border and its cheats are the No-Intro name's, as for a zip (the name from the 7z's stored CRC)
T=$(newroot t44named)
cp "$Z/mystery.7z" "$T/root/roms/mystery.7z"
mkborder "$T/root/borders/MegaDrive/Streets of Rage 2 (USA).png"
printf 'border=1\nborder_download=0\n' >>"$T/root/genplus-ps5.ini"
mkdir -p "$T/root/cheats/MegaDrive"
printf 'cheats = 1\ncheat0_desc = "Infinite lives"\ncheat0_code = "FFA3BF:0003"\ncheat0_enable = false\n' >"$T/root/cheats/MegaDrive/Streets of Rage 2 (USA).cht"
rc=$(run "$T" "0:0;$(QUITAT 100)" "" "$T/root/roms/mystery.7z")
expect "[ $rc = 0 ] && grep -q '\[border\] mystery -> MegaDrive/Streets of Rage 2 (USA).png' $T/root/logs/boot.log" "the border of the game the 7z's CRC names"
expect "grep -q 'Loaded 1 cheats from .*cheats/MegaDrive/Streets of Rage 2 (USA).cht' $T/root/logs/boot.log" "and its cheats"
nosan "$T"
# d. what can't be played says why, on the screen (and the app goes on)
T=$(newroot t44bad)
cp "$Z/disc.7z" "$Z/encrypted.7z" "$Z/encrypted-header.7z" "$Z/bzip2.7z" "$Z/toobig.7z" "$Z/block.7z" "$Z/truncated.7z" "$Z/ppmd-mem.7z" "$T/root/roms/"
badcase() { # archive, what the log says
	rc=$(run "$T" "0:0;60:$CROSS;62:0" "40" "$T/root/roms/$1")
	expect "[ $rc = 0 ] && grep -q 'could not start .*/$1: $2' $T/root/logs/boot.log && [ -f $T/dump/flip00040.ppm ]" "$1: not started, the screen says why ($2)"
}
badcase disc.7z "a disc image inside the 7z"
badcase encrypted.7z "an encrypted 7z"
badcase encrypted-header.7z "an encrypted 7z"
badcase bzip2.7z "an unsupported compression method"
badcase toobig.7z "too large"
badcase ppmd-mem.7z "too large"
badcase block.7z "a solid block over 64 MiB"
badcase truncated.7z "the 7z is damaged"
nosan "$T"
# the messages and the empty shelf's list of files in each language
for L in 1 2 3 4; do
	T=$(newroot t44_$L)
	echo "language=$L" >>"$T/root/genplus-ps5.ini"
	cp "$Z/disc.7z" "$Z/encrypted.7z" "$Z/bzip2.7z" "$Z/toobig.7z" "$Z/block.7z" "$Z/truncated.7z" "$T/"
	: >"$T/missing.txt"
	rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "0:0;$(SHELFQUIT_AT 40)" "")
	for a in disc encrypted bzip2 toobig block truncated; do
		rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt run "$T" "0:0;60:$CROSS;62:0" "" "$T/$a.7z")
	done
	python3 - $T/missing.txt $PWD/frontend/fe_i18n.cpp > $T/untranslated.txt <<'PY'
import re, sys
src = open(sys.argv[2], encoding='utf-8').read()
translated = set(re.findall(r'"((?:[^"\\]|\\.)*)"', src))
spec = re.compile(r'%(?:%|[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z)?[diouxXeEfgGcsp])')
formats = [re.compile('^' + ''.join('.*' if spec.fullmatch(part) else re.escape(part)
                                    for part in re.split('(' + spec.pattern + ')', f)) + '$', re.S)
           for f in translated if '%' in f]
names = {'English', 'Español', 'Português (Brasil)', 'Français', 'Deutsch', 'USB', 'NFS'}
try:
    lines = open(sys.argv[1], encoding='utf-8').read().splitlines()
except FileNotFoundError:
    lines = []
for t in lines:
    if t in translated or t in names or not re.search('[A-Za-z]{2}', t) or any(f.match(t) for f in formats):
        continue
    if re.search(r'Mega Drive {3}MD', t) or re.search(r'MegaDrive  \.md', t):
        continue
    print(t)
PY
	expect "[ ! -s $T/untranslated.txt ] && [ \$(grep -c 'could not start' $T/root/logs/boot.log) -ge 1 ]" "language $L: the 7z messages and the empty shelf are translated ($(head -c 200 $T/untranslated.txt | tr '\n' '|'))"
	nosan "$T"
done
# e. on a share: a 7z is not opened by the scan (its folder's name gives its system), the naming pass reads its list (system and
# CRC, nothing unpacked), the next scan names it and hides a disc; a Game Gear 7z started from the share gets its GameGear border
T=$(newroot t44net)
mkdir -p "$T/share/misc"
cp "$Z/pocket.7z" "$T/share/misc/pocket.7z"
cp "$Z/mystery.7z" "$T/share/mystery.7z"
cp "$Z/disc.7z" "$T/share/misc/disc.7z"
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=420 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0" "")
expect "grep -q '\[games\] naming 3 network ROM(s) by CRC' $T/root/logs/boot.log" "the scan opened none of the three 7z: the pass reads them"
expect "grep -q 'misc/pocket.7z \[md\]' $T/root/logs/boot.log && grep -q 'misc/pocket.7z \[gg\]' $T/root/logs/boot.log" "the 7z moves to the Game Gear once its list was read"
expect "grep -q 'games/mystery.7z \[md\] -> \"Streets of Rage 2 (USA)\" (by CRC)' $T/root/logs/boot.log" "and is named by the CRC it stores"
expect "grep -q 'misc/disc.7z \[md\]' $T/root/logs/boot.log && grep -q '^sys:/smb/10.0.0.5/games/misc/disc.7z	[0-9]*	[0-9]*	none' $T/root/covers/crc-cache.txt" "a disc 7z: listed until read, then remembered as none"
expect "[ \$(grep -c 'misc/disc.7z: a disc image inside a 7z' $T/root/logs/boot.log) = 1 ] && grep -q '^/smb/10.0.0.5/games/misc/disc.7z	[0-9]*	[0-9]*	fail' $T/root/covers/crc-cache.txt" "the pass opened it once: no CRC to look for, remembered as such"
nosan "$T"
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=200 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0" "")
expect "! grep -q 'disc.7z \[' $T/root/logs/boot.log && grep -q 'misc/pocket.7z \[gg\]' $T/root/logs/boot.log && ! grep -q 'naming .* network ROM' $T/root/logs/boot.log" "the next start: the disc is gone, the rest named from the cache, nothing read"
nosan "$T"
T=$(newroot t44netrun)
mkdir -p "$T/share/misc"
cp "$Z/pocket.7z" "$T/share/misc/pocket.7z"
mkborder "$T/root/borders/GameGear/pocket.png" 274 0 1646 1080
mkborder "$T/root/borders/MegaDrive/pocket.png"
printf 'border=1\nborder_download=0\n' >>"$T/root/genplus-ps5.ini"
echo "smb://10.0.0.5/games" >"$T/root/shares.txt"
rc=$(GENPLUS_HOST_REALTIME=1 MAXFLIPS=900 GENPLUS_HOST_NETFS_DIR="$T/share" run "$T" "0:0;150:$CROSS;152:0;$(QUITAT 300)" "280")
expect "[ $rc = 0 ] && grep -q 'loading /smb/10.0.0.5/games/misc/pocket.7z -> Pocket.gg' $T/root/logs/boot.log && grep -q 'running \"pocket\" (Game Gear)' $T/root/logs/boot.log" "a Game Gear 7z started from the share runs"
expect "grep -q '\[border\] pocket -> GameGear/pocket.png (own file)' $T/root/logs/boot.log" "with its GameGear border (the loader's system)"
nosan "$T"
fi

if want 65; then
echo "== 65. netplay (2.3.0): two consoles through the pause menu's Netplay screen (the host's address typed on the keyboard), each player's pad on both, a pause on one stops both, frames run again (rollback) without a disagreement, the host's state load reaches the other, the other's battery save stays its own and its game comes back, another game refused, the texts translated, an MD+ game's CD audio kept the same through rollbacks, this console's internet address on the Netplay screen"
npstart() { # dir pad dumps rom [VAR=value...]
	local t=$1 pad=$2 dumps=$3 rom=$4
	shift 4
	( env "$@" GENPLUS_HOST_OFFLINE=1 GENPLUS_HOST_REALTIME=1 GENPLUS_PS5_ROOT=$t/root GENPLUS_PS5_HOMEBREW=$t/homebrew \
		GENPLUS_HOST_DUMP_DIR=$t/dump GENPLUS_HOST_DUMP=$dumps GENPLUS_HOST_MAX_FLIPS=3000 GENPLUS_HOST_PAD="$pad" \
		ASAN_OPTIONS=detect_leaks=0 timeout 150 "$BIN" "$rom" >"$t/out.txt" 2>&1; echo $? >"$t/rc.txt" ) &
}
# the pause menu (L3 + R3 at flip $1), down to Netplay (the ninth row), then the steps after it (osk_pad.py's), back to the game
# (a console with the host's address saved opens it at flip 120, the host's at 60: the host is hosting by then)
npmenu() { # flip steps
	local f=$1 steps=$2
	printf '%s:%x;%s:0;%s' "$f" $((0x$L3R3)) $((f + 2)) "$(printf 'frame %d\npress DOWN 8\npress CROSS\nwait 10\n%s\nwait 20\npress CIRCLE\nwait 10\npress CIRCLE\n' $((f + 20)) "$steps" | python3 tests/osk_pad.py 2>/dev/null)"
}
nphold() { printf ';%s:%s;%s:0' "$1" "$3" "$2"; }
npquit() { printf ';%s:%x;%s:0;%s:%s;%s:0;%s:%s;%s:0' "$1" $((0x$L3R3)) $(($1 + 2)) $(($1 + 20)) $UP $(($1 + 22)) $(($1 + 30)) $CROSS $(($1 + 32)); }
nprb() { local n; n=$(sed -n 's/.*\[netplay\] the session: \([0-9]*\) rollback(s).*/\1/p' "$1" | tail -1); echo "${n:-0}"; }
nprs() { sed -n 's/.*\[netplay\] the session: .* \([0-9]*\) resync(s).*/\1/p' "$1" | tail -1; }
# a colour in one of a console's pictures (dir colour flip...): a console shows the other's pad at another flip than the
# other's own (it started later, and its menus flip slower), so a window of pictures is looked at
npcolour() { local d=$1 c=$2 f; shift 2; for f in "$@"; do $CHECK $d/dump/flip00$f.ppm 960 540 $c >/dev/null && return 0; done; return 1; }
NPORT=$((40000 + RANDOM % 9000))
H=$(newroot t65h); J=$(newroot t65j)
$ROM "$H/root/roms/np.md" netplay >/dev/null
cp "$H/root/roms/np.md" "$J/root/roms/np.md"
printf 'netplay_port=%d\n' $NPORT >>"$H/root/genplus-ps5.ini"
printf 'netplay_port=%d\nlanguage=2\n' $NPORT >>"$J/root/genplus-ps5.ini"
# (2.6.0: both with run-ahead set: on before the session, then netplay runs the frames its own way, frames run again included)
echo "runahead=2" >>"$H/root/genplus-ps5.ini"
echo "runahead=2" >>"$J/root/genplus-ps5.ini"
# the host: Netplay, Host a game; B (player 1) held 400-500, tapped at 540 and 580; quits at 1300. The other: types the
# host's address, Join a game; B (player 2) tapped at 520 and 560, held 600-700, tapped at 720 and 740; in its pause
# menu 760-860 (both wait, then go on); quits after the host left.
HPAD="0:0;$(npmenu 60 'press DOWN 5
press CROSS')$(nphold 400 500 $CROSS)$(nphold 540 550 $CROSS)$(nphold 580 590 $CROSS)$(npquit 1300)"
JPAD="0:0;$(npmenu 60 'press DOWN 2
field 127.0.0.1
press DOWN 4
press CROSS')$(nphold 520 530 $CROSS)$(nphold 560 570 $CROSS)$(nphold 600 700 $CROSS)$(nphold 720 730 $CROSS)$(nphold 740 750 $CROSS);760:$L3R3;762:0;860:$CIRCLE;862:0$(npquit 1500)"
npstart "$H" "$HPAD" "410,430,450,470,490,620,640,660,680,700,720,740,760,780,800,820,840,860,900,940" "$H/root/roms/np.md"
sleep 0.3
npstart "$J" "$JPAD" "300,320,340,360,380,400,420,440,460,480,500,520,540,560,650" "$J/root/roms/np.md" GENPLUS_HOST_I18N_MISSING="$J/missing.txt"
wait
expect "[ \"\$(cat $H/rc.txt)\" = 0 ] && [ \"\$(cat $J/rc.txt)\" = 0 ]" "two consoles: both exit 0"
expect "grep -q '\[netplay\] hosting on TCP $NPORT' $H/root/logs/boot.log && grep -q '\[netplay\] playing: player(s) 1 to 1 here' $H/root/logs/boot.log" "the host hosts from the pause menu's Netplay screen"
expect "grep -q 'netplay_address=127.0.0.1' $J/root/genplus-ps5.ini && grep -q '\[netplay\] joining 127.0.0.1 on TCP $NPORT' $J/root/logs/boot.log && grep -q '\[netplay\] playing: player(s) 2 to 2 here' $J/root/logs/boot.log" "the other types the host's address on the keyboard and joins as player 2"
expect "grep -q 'epoch 1: the host.s state loaded' $J/root/logs/boot.log" "... and gets the host's game"
expect "npcolour $H red 410 430 450 470 490 && npcolour $J red 300 320 340 360 380 400 420 440 460 480 500 520 540 560" "player 1's B (the host's pad): red on both consoles"
expect "npcolour $H green 620 640 660 680 700 720 740 760 780 800 820 840 && $CHECK $J/dump/flip00650.ppm 960 540 green >/dev/null" "player 2's B (the other console's pad): green on both"
box=no
for f in 00860 00900 00940; do $CHECK $H/dump/flip$f.ppm 960 965 26 24 48 >/dev/null 2>&1 && box=yes; done
paused_at=$(sed -n 's/.*\[netplay\] waiting at frame \([0-9]*\): Netplay: paused on another console.*/\1/p' $H/root/logs/boot.log | tail -1)
ended_at=$(sed -n 's/.*\[netplay\] disconnected (epoch [0-9]*, frame \([0-9]*\),.*/\1/p' $H/root/logs/boot.log | tail -1)
expect "[ $box = yes ] && [ -n \"$paused_at\" ]" "the other console in its pause menu: the host's game waits, and says why"
expect "[ -n \"$paused_at\" ] && [ -n \"$ended_at\" ] && [ ${ended_at:-0} -gt $(( ${paused_at:-0} + 60 )) ]" "... and when it is back in the game, both go on (the host waited at frame ${paused_at:-?}, left at ${ended_at:-?})"
rb=$(( $(nprb $H/root/logs/boot.log) + $(nprb $J/root/logs/boot.log) ))
expect "[ \"\$(nprs $H/root/logs/boot.log)\" = 0 ] && [ \"\$(nprs $J/root/logs/boot.log)\" = 0 ] && [ $rb -gt 0 ] && ! grep -q 'the game differs' $H/root/logs/boot.log" "frames were run again ($rb rollback(s) on the two) and the two never disagreed (the state checksums compared about once a second)"
expect "grep -q 'stopped: The host closed the session' $J/root/logs/boot.log && grep -q 'game is back as it was before the session' $J/root/logs/boot.log" "the host quits: the other console is told, and gets its own game back"
expect "grep -q '\[emu\] run-ahead: 2 frame(s)\$' $H/root/logs/boot.log && grep -q '\[emu\] run-ahead: 2 frame(s)\$' $J/root/logs/boot.log" "  (2.6.0: both had run-ahead 2 on before the session; the session's frames are netplay's, and the two never disagreed)"
# what was shown untranslated: only the game's name and texts already translated (the language tests' filter)
python3 - "$J/missing.txt" $PWD/frontend/fe_i18n.cpp >"$J/untranslated.txt" 2>/dev/null <<'PY'
import re, sys
src = open(sys.argv[2], encoding='utf-8').read()
translated = set(re.findall(r'"((?:[^"\\]|\\.)*)"', src))
spec = re.compile(r'%(?:%|[-+ #0]*\d*(?:\.\d+)?(?:hh|h|ll|l|z)?[diouxXeEfgGcsp])')
formats = [re.compile('^' + ''.join('.*' if spec.fullmatch(part) else re.escape(part)
                                    for part in re.split('(' + spec.pattern + ')', f)) + '$')
           for f in translated if '%' in f]
for line in open(sys.argv[1], encoding='utf-8'):
    t = line.rstrip('\n')
    if t in translated or t == 'np' or not re.search('[A-Za-z]{2}', t) or any(f.match(t) for f in formats):
        continue
    print(t)
PY
expect "grep -q 'O anfitrião encerrou a sessão.' $J/root/logs/boot.log && [ ! -s $J/untranslated.txt ]" "Portuguese: every netplay text shown is translated ($(tr '\n' '|' <"$J/untranslated.txt" 2>/dev/null | head -c 300))"
expect "! grep -q 'runtime error\|AddressSanitizer' $H/out.txt $J/out.txt" "no sanitizer reports"

# the host brings two controllers (players 1 and 2); the other is player 3; the host loads a state during the session and
# the other gets it; the other can't load one; it quits first and the host plays on alone
H=$(newroot t65h3); J=$(newroot t65j3)
$ROM "$H/root/roms/np.md" netplay >/dev/null
cp "$H/root/roms/np.md" "$J/root/roms/np.md"
NPORT=$((NPORT + 1))
printf 'netplay_port=%d\nnetplay_players=2\n' $NPORT >>"$H/root/genplus-ps5.ini"
printf 'netplay_port=%d\nnetplay_address=127.0.0.1\n' $NPORT >>"$J/root/genplus-ps5.ini"
HPAD="0:0;$(npmenu 60 'press DOWN 5
press CROSS');380:$L2UP;382:0$(nphold 400 480 $CROSS);700:$L2DOWN;702:0$(npquit 1100)"
JPAD="0:0;$(npmenu 120 'press DOWN 6
press CROSS');800:$L2DOWN;802:0$(npquit 1000)"
npstart "$H" "$HPAD" "540,560,580,600,620,640" "$H/root/roms/np.md" GENPLUS_HOST_PADS=2 GENPLUS_HOST_PAD2="0:0;500:4000;620:0"
sleep 0.3
npstart "$J" "$JPAD" "420,440,460,480,500,520,540,560,580,600,620,640,660,680,700,720,740,760" "$J/root/roms/np.md"
wait
expect "[ \"\$(cat $H/rc.txt)\" = 0 ] && [ \"\$(cat $J/rc.txt)\" = 0 ]" "two players on the host and one on the other: both exit 0"
expect "grep -q 'playing: player(s) 1 to 2 here' $H/root/logs/boot.log && grep -q 'playing: player(s) 3 to 3 here' $J/root/logs/boot.log" "players 1-2 on the host, 3 on the other"
expect "npcolour $H green 540 560 580 600 620 640 && npcolour $J green 420 440 460 480 500 520 540 560 580 600 620 640 660 680 700 720 740 760" "the host's second controller is player 2 (green on both)"
expect "grep -q 'load state 1: ok' $H/root/logs/boot.log && grep -q 'epoch 2 (the host.s game changed)' $H/root/logs/boot.log && grep -q 'epoch 2: the host.s state loaded' $J/root/logs/boot.log" "the host loads a state: the other console gets it"
expect "grep -q 'load state 1: refused, netplay' $J/root/logs/boot.log" "the other console can't load one"
expect "grep -q 'Player 3 left the game' $H/root/logs/boot.log && grep -q 'hosting: nobody else in (a console left)' $H/root/logs/boot.log" "it quits first: the host says player 3 left, and plays on alone"
expect "! grep -q 'the game differs' $H/root/logs/boot.log && ! grep -q 'runtime error\|AddressSanitizer' $H/out.txt $J/out.txt" "no disagreement, no sanitizer reports"

# battery RAM: the game writes \$42 to it, \$FF while player 1's B is held. The host holds B all through the session: the
# other plays the host's battery RAM (\$FF), writes no battery save while it does, and has its own (\$42) back after
H=$(newroot t65hs); J=$(newroot t65js)
$ROM "$H/root/roms/save.md" sram >/dev/null
cp "$H/root/roms/save.md" "$J/root/roms/save.md"
NPORT=$((NPORT + 1))
printf 'netplay_port=%d\n' $NPORT >>"$H/root/genplus-ps5.ini"
printf 'netplay_port=%d\nnetplay_address=127.0.0.1\n' $NPORT >>"$J/root/genplus-ps5.ini"
HPAD="0:0;$(npmenu 60 'press DOWN 5
press CROSS')$(nphold 300 900 $CROSS)$(npquit 1000)"
JPAD="0:0;$(npmenu 120 'press DOWN 6
press CROSS')$(npquit 1200)"
npstart "$H" "$HPAD" "" "$H/root/roms/save.md"
sleep 0.3
npstart "$J" "$JPAD" "" "$J/root/roms/save.md"
wait
S=$J/root/saves/MegaDrive/save.srm
during=$(awk '/\[netplay\] joining/{on=1} /game is back as it was before the session/{on=0} on && /battery save ->/{n++} END{print n+0}' $J/root/logs/boot.log)
expect "[ \"\$(cat $H/rc.txt)\" = 0 ] && [ \"\$(cat $J/rc.txt)\" = 0 ] && grep -q 'game is back as it was before the session' $J/root/logs/boot.log" "a game with battery RAM: both exit 0, the other's game comes back"
expect "[ \"$during\" = 0 ] && [ -f $S ] && python3 -c 'import sys; d=open(\"$S\",\"rb\").read(); sys.exit(0 if 0x42 in d and 0xff not in d[1:2] else 1)'" "the other wrote no battery save during the session, and its save is its own (\$42)"
expect "! grep -q 'the game differs' $H/root/logs/boot.log && ! grep -q 'runtime error\|AddressSanitizer' $H/out.txt $J/out.txt" "no disagreement, no sanitizer reports"

# another game: refused, and the console that asked says why
H=$(newroot t65hr); J=$(newroot t65jr)
$ROM "$H/root/roms/np.md" netplay >/dev/null
$ROM "$J/root/roms/np.md" ntsc >/dev/null
NPORT=$((NPORT + 1))
printf 'netplay_port=%d\n' $NPORT >>"$H/root/genplus-ps5.ini"
printf 'netplay_port=%d\nnetplay_address=127.0.0.1\n' $NPORT >>"$J/root/genplus-ps5.ini"
npstart "$H" "0:0;$(npmenu 60 'press DOWN 5
press CROSS')$(npquit 500)" "" "$H/root/roms/np.md"
sleep 0.3
npstart "$J" "0:0;$(npmenu 120 'press DOWN 6
press CROSS
wait 60')$(npquit 400)" "" "$J/root/roms/np.md"
wait
expect "grep -q 'refused ([0-9]* rom)' $H/root/logs/boot.log && grep -q 'stopped: The host is playing another game, or another version of it.' $J/root/logs/boot.log" "another game: the host refuses it, the other is told why"
expect "grep -q '\[netplay\] hosting: nobody else in' $H/root/logs/boot.log && ! grep -q 'epoch 1' $H/root/logs/boot.log" "... and the host's game goes on alone"
nosan "$H"

# CD audio (MD+): the MegaSD's CD audio is clocked from the sound buffers' timing, which a load resets: it comes with the
# state, so the frames the host runs again (the other's B taps) leave the two consoles the same
H=$(newroot t65hc); J=$(newroot t65jc)
$ROM "$H/root/roms/mdp.md" mdplus >/dev/null
$CD "$H/root/roms/mdp.cue" --loop >/dev/null
cp "$H/root/roms/"mdp* "$J/root/roms/"
NPORT=$((NPORT + 1))
printf 'netplay_port=%d\n' $NPORT >>"$H/root/genplus-ps5.ini"
printf 'netplay_port=%d\nnetplay_address=127.0.0.1\n' $NPORT >>"$J/root/genplus-ps5.ini"
npstart "$H" "0:0;$(npmenu 60 'press DOWN 5
press CROSS')$(npquit 1000)" "" "$H/root/roms/mdp.md"
sleep 0.3
npstart "$J" "0:0;$(npmenu 120 'press DOWN 6
press CROSS')$(nphold 300 310 $CROSS)$(nphold 360 370 $CROSS)$(nphold 420 430 $CROSS)$(nphold 480 490 $CROSS)$(nphold 540 550 $CROSS)$(nphold 600 610 $CROSS)$(npquit 1100)" "" "$J/root/roms/mdp.md"
wait
rb=$(nprb $H/root/logs/boot.log)
expect "[ \"\$(cat $H/rc.txt)\" = 0 ] && [ \"\$(cat $J/rc.txt)\" = 0 ] && grep -q 'playing: player(s) 2 to 2 here' $J/root/logs/boot.log" "an MD+ game with its CD audio: both exit 0, the other joined"
expect "[ $rb -gt 0 ] && [ \"\$(nprs $H/root/logs/boot.log)\" = 0 ] && [ \"\$(nprs $J/root/logs/boot.log)\" = 0 ] && ! grep -q 'the game differs' $H/root/logs/boot.log" "... the host ran frames again ($rb rollback(s)) and the two never disagreed"
nosan "$H"

# the Netplay screen shows this console's internet address, asked of a public service (a local server here, that
# answers as api.ipify.org does); a service that answers something else than an address gives none
for v in ip bad; do
	T=$(newroot t65$v)
	$ROM "$T/root/roms/np.md" netplay >/dev/null
	mkdir -p "$T/srv" && printf '203.0.113.7\n' >"$T/srv/ip.txt" && printf '<html>busy</html>\n' >"$T/srv/bad.txt"
	PORT=18147
	(cd "$T/srv" && exec python3 -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
	SRVPID=$!
	sleep 1
	export GENPLUS_PUBLIC_IP_URL="http://127.0.0.1:$PORT/$v.txt"
	rc=$(OFFLINE= GENPLUS_HOST_REALTIME=1 run "$T" "0:0;$(npmenu 60 'wait 120')$(npquit 400)" "" "$T/root/roms/np.md")
	unset GENPLUS_PUBLIC_IP_URL
	kill $SRVPID 2>/dev/null
done
T=$(dirname $T)
expect "grep -q 'internet address: http://127.0.0.1:18147/ip.txt answered' $T/t65ip/root/logs/boot.log && grep -q 'internet address (host build): 203.0.113.7' $T/t65ip/root/logs/boot.log" "the Netplay screen's internet address: the service's answer"
expect "grep -q 'internet address: http://127.0.0.1:18147/bad.txt answered something else' $T/t65bad/root/logs/boot.log && ! grep -q 'internet address (host build)' $T/t65bad/root/logs/boot.log" "... and none from an answer that isn't an address"
fi

if want 66; then
echo "== 66. RetroAchievements (2.4.0): nothing without an account; log in from Settings (password masked, sent once, never kept: only the token, owner-only); the token at the next start; a cartridge by its file's hash (plain, .zip, .7z), a Sega CD disc by its first sector; unlocks from the game's memory (the Mega Drive's 68000 RAM and battery RAM, the Sega CD's through the core's memory map), leaderboard, rich presence, list, mastery; hardcore: no state loaded, no cheats, no rewind, no netplay, Europe (PAL) not allowed, the reset when it is turned on; offline and an old helper; nothing secret in a log; a 32X game, on PicoDrive (2.5.0)"
# A local stand-in for retroachievements.org (tests/fake_ra_server.py, the answers in rcheevos's recorded format) and the
# real helper in front of it: the app talks to the helper as on the console, the helper to the stand-in over plain HTTP
# (GENPLUS_RA_TEST_HOST, host builds only). The test ROM (make_test_rom.py ra) puts the pad's buttons held in RAM $FF0010,
# a frame counter in $FF0011 and $5A in its battery RAM's second byte, once a frame: the set's achievements read those
# (the core keeps the 68000's RAM with its bytes swapped in pairs: RA $0011 is $FF0010, $0010 is $FF0011).
waitfor() { for i in $(seq 1 50); do grep -q "$2" "$1" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
stop_helpers() { pkill -f 'build/host/genplus-ps5-(installer|helper)' 2>/dev/null; pkill -f 'received.elf' 2>/dev/null; sleep 0.3; }
stop_helpers
VER=$(sed -n 's/^VERSION ?= //p' Makefile)
RA_PORT=$((40000 + RANDOM % 5000))
RA_HOST="http://127.0.0.1:$RA_PORT"
RA_PASS='Pa$$w0rd!'
RA_PASS_FORM='Pa%24%24w0rd%21'
RA_TOKEN='tok-SECRET-0123456789'
RA_SRV=; RA_HLP=
md5of() { python3 -c "import hashlib,sys; print(hashlib.md5(open(sys.argv[1],'rb').read()).hexdigest())" "$1"; }
ra_setup() { # name -> $T with the test ROM and the stand-in's config ($RA_UNLOCKED: ids the player already has, hardcore)
	T=$(newroot "$1")
	$ROM "$T/root/roms/RA Test.md" ra >/dev/null
	RA_HASH=$(md5of "$T/root/roms/RA Test.md")
	# the Sega CD test disc's hash: the MD5 of its first sector's first 512 bytes (rcheevos's rc_hash_sega_cd)
	RA_CD_HASH=$(python3 -B -c "import hashlib,sys; sys.path.insert(0, sys.argv[1]); import make_test_cd; print(hashlib.md5(make_test_cd.header('U')[:512]).hexdigest())" "$PWD/tests")
	python3 - "$RA_HASH" "$T/ra.json" "$RA_PASS" "$RA_TOKEN" "${RA_UNLOCKED:-}" "$RA_CD_HASH" <<'PY'
import json, sys
h, out, password, token, unlocked, cd = sys.argv[1:7]
ach = lambda i, t, d, p, m: {"ID": i, "Title": t, "Description": d, "Flags": 3, "Points": p, "MemAddr": m, "Author": "test",
                            "BadgeName": "%05d" % i, "Created": 1367266583, "Modified": 1376929305}
game = {"Success": True, "GameId": 4321, "Title": "Genesis RA Test", "ConsoleId": 1, "ImageIconUrl": "http://127.0.0.1/Images/1.png",
        "RichPresenceGameId": 4321, "RichPresencePatch": "Format:Number\nFormatType=VALUE\n\nDisplay:\nFrame @Number(0xH0010)\n",
        "Sets": [{"AchievementSetId": 99, "GameId": 4321, "Title": None, "Type": "core", "ImageIconUrl": "http://127.0.0.1/Images/1.png",
                  "Achievements": [ach(101, "Press B", "Hold B on the first controller", 5, "0xH0011=16"),
                                   ach(102, "Battery check", "The game wrote its battery RAM; 200 frames went by", 10, "0xH010001=90_0xH0010=200"),
                                   ach(103, "Hold on", "Hold B for 100 frames", 25, "M:0xH0011=16.100."),
                                   ach(104, "Secret room", "Only a cheat gets here", 50, "0xH0012=66")],
                  "Leaderboards": [{"ID": 201, "Title": "Quick B", "Description": "The frame counter when B is let go",
                                    "Mem": "STA:0xH0011=16::CAN:0=1::SUB:0xH0011=0::VAL:0xH0010", "Format": "VALUE"}]}]}
# the Sega CD disc: its 68000 RAM's first word is the colour the stand-in BIOS shows ($000E, red: RA $0000 = 14); PRG-RAM
# from RA $010000 (the core's memory map)
cdgame = {"Success": True, "GameId": 4322, "Title": "Genesis RA Test CD", "ConsoleId": 9, "ImageIconUrl": "http://127.0.0.1/Images/1.png",
          "RichPresenceGameId": 4322, "RichPresencePatch": "Format:Number\nFormatType=VALUE\n\nDisplay:\nColour @Number(0xH0000) PRG @Number(0xH010000)\n",
          "Sets": [{"AchievementSetId": 98, "GameId": 4322, "Title": None, "Type": "core", "ImageIconUrl": "http://127.0.0.1/Images/1.png",
                    "Achievements": [ach(111, "Disc", "The disc runs", 5, "0xH0000=200")], "Leaderboards": []}]}
json.dump({"user": "Tester", "password": password, "token": token, "expired_token": "tok-EXPIRED-000",
           "games": {h: game, cd: cdgame}, "unlocked_hardcore": [int(x) for x in unlocked.split()]}, open(out, "w"))
PY
}
ra_token() { mkdir -p "$T/root/retroachievements" && printf 'user=Tester\ntoken=%s\n' "${1:-$RA_TOKEN}" >"$T/root/retroachievements/login.txt"; }
ra_server() {
	python3 tests/fake_ra_server.py $RA_PORT "$T/ra.json" "$T/ra-requests.jsonl" >>"$T/ra-server.txt" 2>&1 &
	RA_SRV=$!
	for i in $(seq 1 40); do grep -q "fake RetroAchievements" "$T/ra-server.txt" 2>/dev/null && break; sleep 0.1; done
}
ra_helper() {
	GENPLUS_HOST_LOG_SECRETS=${LOGSECRETS:-} GENPLUS_RA_TEST_HOST=$RA_HOST GENPLUS_PS5_ROOT=$T/root ASAN_OPTIONS=detect_leaks=0 timeout 150 "$HELPER" >"$T/helper.txt" 2>&1 &
	RA_HLP=$!
	waitfor "$T/root/logs/helper.log" "listening" || sleep 1
}
ra_stop() { [ -n "$RA_SRV" ] && kill $RA_SRV 2>/dev/null; [ -n "$RA_HLP" ] && kill $RA_HLP 2>/dev/null; wait $RA_SRV $RA_HLP 2>/dev/null; RA_SRV=; RA_HLP=; stop_helpers; }
rarun() { GENPLUS_RA_HOST=$RA_HOST GENPLUS_HOST_RA_CLOCK=${RA_CLOCK:-1} GENPLUS_HOST_LOG_SECRETS=${LOGSECRETS:-} run "$@"; }
ra_req() { # key=value... -> how many requests the stand-in got with all of them
	python3 - "$T/ra-requests.jsonl" "$@" <<'PY'
import json, sys
want = [a.split("=", 1) for a in sys.argv[2:]]
n = 0
try:
    for line in open(sys.argv[1]):
        e = json.loads(line)
        n += all(str(e.get(k)).lower() == v.lower() for k, v in want)
except FileNotFoundError:
    pass
print(n)
PY
}
ra_note() { grep -c "\[ra\] notification: $1" "$T/root/logs/boot.log"; } # notifications whose text starts so
no_secret() { # files... -> none holds the password or the token, in any form
	! grep -q -F -e "$RA_PASS" -e "$RA_PASS_FORM" -e "$RA_TOKEN" "$@" 2>/dev/null
}
ra_shot() { [ -n "${SHOTS:-}" ] && [ -f "$1" ] && mkdir -p "$SHOTS" && python3 -c "import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[2])" "$1" "$SHOTS/$2" && echo "  (screen saved: $SHOTS/$2)"; true; }
waitlog() { for i in $(seq 1 300); do grep -q "$1" "$T/root/logs/boot.log" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
B_HOLD() { echo "$1:$CROSS;$2:0"; } # Mega Drive B (Cross) held from flip $1 to $2
# the pause menu at flip $1, then Down $2 times (with an account: 8 is Achievements, 9 Hardcore mode, 10 Netplay)
PAUSE_DOWN() { local f=$1 n=$2 out="$1:$L3R3;$(($1 + 2)):0"; f=$((f + 20)); for i in $(seq 1 $n); do out="$out;$f:$DOWN;$((f + 2)):0"; f=$((f + 4)); done; echo "$out"; }
L2R2HOLD() { echo "$1:$L2R2;$2:0"; }

# 66a: no account -> nothing happens: no request, no thread, the menus as in 2.3.0
ra_setup t66a
ra_server; ra_helper
rc=$(rarun "$T" "0:0;60:$L2UP;62:0;80:$L2DOWN;82:0;100:$L3R3;102:0;110:$UP;112:0;120:$CROSS;122:0" "105" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ]" "no account: exit code 0 (got $rc)"
expect "grep -q 'no RetroAchievements login: achievements off' $T/root/logs/boot.log" "no account: achievements off at start"
expect "[ \$(ra_req) = 0 ] && ! grep -q '\[ra\] r=\|\[ra\] notification' $T/root/logs/boot.log && ! grep -q 'RetroAchievements' $T/root/logs/helper.log" "no account: no request made, nothing asked of the helper"
expect "[ ! -e $T/root/retroachievements/login.txt ] && grep -q 'load state 1: ok' $T/root/logs/boot.log" "no account: a state loads as before (no hardcore without an account)"
expect "grep -q 'pause menu (RetroAchievements rows: no)' $T/root/logs/boot.log" "no account: the pause menu is 2.3.0's (no Achievements, no Hardcore mode)"
expect "grep -q 'ra_hardcore=1' $T/root/genplus-ps5.ini" "hardcore mode is on by default (as RetroAchievements asks)"
nosan "$T"
ra_stop

# 66b: log in from Settings with the on-screen keyboard; then the row says who
ra_setup t66b
ra_server; LOGSECRETS=1 ra_helper
PAD=$(printf 'frame 70\npress TRIANGLE\nframe 110\npress UP 7\nwait 30\npress CROSS\nframe 230\npress DOWN\npress CROSS\nframe 270\ntype Tester\npress OPTIONS\nframe 390\ntype %s\nframe 680\npress OPTIONS\nframe 800\npress CIRCLE\nframe 860\npress CIRCLE\nframe 900\npress OPTIONS\nframe 910\npress CROSS\n' "$RA_PASS" | python3 tests/osk_pad.py 2>/dev/null)
rc=$(LOGSECRETS=1 rarun "$T" "$PAD" "170,220,665,780,840")
expect "[ $rc = 0 ]" "login: exit code 0 (got $rc)"
expect "[ \$(ra_req r=login2 u=Tester password_ok=True) = 1 ]" "login: the password went to the server once, right, as login2"
expect "grep -q \"^token=$RA_TOKEN\$\" $T/root/retroachievements/login.txt && grep -q '^user=Tester$' $T/root/retroachievements/login.txt" "login: the server's token saved in retroachievements/login.txt"
expect "[ \$(stat -c %a $T/root/retroachievements/login.txt) = 600 ] && [ \$(stat -c %a $T/root/retroachievements) = 700 ]" "login: the file is the owner's only (600, folder 700)"
expect "! grep -r -q -F -e '$RA_PASS' -e '$RA_PASS_FORM' $T/root $T/out.txt $T/helper.txt" "login: the password is written nowhere (files, logs, output)"
expect "no_secret $T/root/logs/boot.log $T/root/logs/helper.log $T/out.txt $T/helper.txt" "login: the token is in no log"
expect "grep -q '(test) body: r=login2&u=Tester&p=\[redacted\]' $T/root/logs/boot.log && grep -q '(test) body of r=login2: r=login2&u=Tester&p=\[redacted\]' $T/root/logs/helper.log" "redaction: a body logged on purpose shows [redacted] in place of the password, in the app's log and the helper's"
expect "grep -q 'Settings, RetroAchievements: Not logged in' $T/root/logs/boot.log && grep -q 'Settings, RetroAchievements: Tester (1234 points)' $T/root/logs/boot.log" "login: the screen said Not logged in, then Tester (1234 points)"
expect "[ \$(ra_req 'ua=GenesisPlusGXPS5/$VER (PlayStation 5) GenesisPlusGX/1.7.4 rcheevos/12.5') -ge 1 ]" "the User-Agent: GenesisPlusGXPS5/$VER (PlayStation 5) GenesisPlusGX/1.7.4 rcheevos/12.5"
nosan "$T"
ra_shot "$T/dump/flip00170.ppm" ra-1-settings-logged-out.png
ra_shot "$T/dump/flip00220.ppm" ra-2-screen-logged-out.png
ra_shot "$T/dump/flip00665.ppm" ra-3-keyboard-password-masked.png
ra_shot "$T/dump/flip00780.ppm" ra-4-screen-logged-in.png
ra_shot "$T/dump/flip00840.ppm" ra-5-settings-logged-in.png
ra_stop

# 66c: a wrong password: said so, nothing saved
ra_setup t66c
ra_server; ra_helper
PAD=$(printf 'frame 70\npress TRIANGLE\nframe 110\npress UP 7\nwait 30\npress CROSS\nframe 230\npress DOWN\npress CROSS\nframe 270\ntype Tester\npress OPTIONS\nframe 390\ntype wrong\nframe 540\npress OPTIONS\nframe 640\npress CIRCLE\nframe 680\npress CIRCLE\nframe 720\npress OPTIONS\nframe 730\npress CROSS\n' | python3 tests/osk_pad.py 2>/dev/null)
rc=$(rarun "$T" "$PAD" "")
expect "[ $rc = 0 ] && [ \$(ra_req r=login2 password_ok=False) = 1 ]" "a wrong password: sent, refused by the server"
expect "grep -q 'Settings, RetroAchievements: Not logged in | Wrong user name or password.' $T/root/logs/boot.log && [ ! -e $T/root/retroachievements/login.txt ]" "a wrong password: the screen says so, nothing saved"
ra_stop

# 66d: the token at start; the game by its hash; unlocks from the game's memory, the leaderboard, rich presence, the badge
ra_setup t66d
ra_token
ra_server; ra_helper
rc=$(RA_CLOCK=60 rarun "$T" "0:0;$(B_HOLD 100 160);$(PAUSE_DOWN 330 8);380:$CROSS;382:0;440:$CIRCLE;442:0;470:$CIRCLE;472:0;520:$L3R3;522:0;530:$UP;532:0;540:$CROSS;542:0" "150,360,420" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ]" "a game: exit code 0 (got $rc)"
expect "[ \$(ra_req r=login2 token_ok=True) = 1 ] && grep -q 'logging in as Tester with the saved token' $T/root/logs/boot.log" "the saved token logs in at start, quietly"
expect "[ \$(ra_req r=achievementsets m=$RA_HASH) = 1 ] && [ \$(ra_req r=startsession g=4321 h=1) = 1 ] && grep -q 'RA Test.md: hash $RA_HASH (' $T/root/logs/boot.log" "the game identified by its file's hash ($RA_HASH), its set loaded, a hardcore session started"
expect "grep -q 'console 1 (Sega Genesis): 2 memory region(s), 131072 bytes' $T/root/logs/boot.log" "the Mega Drive's memory as RetroArch maps it: the 68000's 64 KiB RAM, then the 64 KiB battery RAM"
expect "[ \$(ra_note 'Genesis RA Test | 0 of 4 achievements unlocked | Hardcore mode') = 1 ]" "at the start: one notification, 0 of 4 achievements unlocked, Hardcore mode"
expect "[ \$(ra_req r=awardachievement a=101 h=1) = 1 ] && [ \$(ra_note 'Press B | Hold B on the first controller | 5 points') = 1 ]" "B held -> 68000 RAM \$FF0010 = \$10 (RA \$0011) -> Press B unlocked (hardcore) and shown"
expect "[ \$(ra_req r=awardachievement a=102 h=1) = 1 ]" "200 frames + the battery RAM's \$5A (RA address \$010001) -> Battery check unlocked"
expect "[ \$(ra_req r=awardachievement a=104) = 0 ] && [ \$(ra_req r=awardachievement a=103) = 0 ]" "the others stay locked (no cheat; B not held 100 frames)"
expect "[ \$(ra_note 'Leaderboard attempt started | Quick B') = 1 ] && [ \$(ra_req r=submitlbentry i=201) = 1 ] && [ \$(ra_note 'Quick B | Your rank: 1 of 1') = 1 ]" "the leaderboard: started with B, submitted when B was let go, the rank shown"
expect "[ \$(ra_req r=ping g=4321) -ge 1 ] && python3 -c \"import json,sys; sys.exit(0 if any(json.loads(l).get('m','').startswith('Frame ') for l in open('$T/ra-requests.jsonl')) else 1)\"" "rich presence in the pings (Frame N, from the counter at \$FF0011)"
expect "[ \$(ra_req get=/Badge/00101.png) = 1 ] && [ -s $T/root/retroachievements/badges/00101.png ]" "the badge fetched through the helper and kept (retroachievements/badges)"
expect "$CHECK $T/dump/flip00150.ppm 960 300 green >/dev/null" "the game runs under the notifications (green while B is held)"
expect "! $CHECK $T/dump/flip00150.ppm 400 900 green >/dev/null 2>&1 && ! $CHECK $T/dump/flip00150.ppm 400 900 red >/dev/null 2>&1" "a notification box over the picture's bottom left"
expect "grep -q 'Unloading game 4321' $T/root/logs/boot.log" "the game unloaded from RetroAchievements when it closed"
expect "no_secret $T/root/logs/boot.log $T/root/logs/helper.log $T/out.txt $T/helper.txt" "the token is in no log"
expect "! grep -q 'runtime error\|AddressSanitizer' $T/out.txt $T/helper.txt" "no sanitizer reports"
ra_shot "$T/dump/flip00150.ppm" ra-6-unlock-toast.png
ra_shot "$T/dump/flip00360.ppm" ra-7-pause-menu-hardcore.png
ra_shot "$T/dump/flip00420.ppm" ra-8-achievements-list.png
ra_stop

# 66e: mastery: the server says 3 of 4 are unlocked; B unlocks the last one
RA_UNLOCKED="102 103 104" ra_setup t66e
ra_token
ra_server; ra_helper
rc=$(rarun "$T" "0:0;$(B_HOLD 100 130);$(QUITAT 400)" "" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && [ \$(ra_note 'Genesis RA Test | 3 of 4 achievements unlocked') = 1 ]" "mastery: the start says 3 of 4"
expect "[ \$(ra_req r=awardachievement a=101 h=1) = 1 ] && [ \$(ra_note 'Game mastered! | Genesis RA Test') = 1 ]" "mastery: the last one unlocked -> Game mastered!"
ra_stop

# 66f: hardcore: a cheat file added while the game runs (written as an FTP upload, as in group 84) would unlock Secret room
# (\$FF0013 = \$42: RA \$0012): it is never applied. No state loads, no rewind; the cheat manager stays shut.
secret_cheat() { mkdir -p "$T/root/cheats/MegaDrive" && N=0 && { echo "cheats = 1"; cht "Secret" "FF0013:42" true; } >"$T/new.cht" && mv "$T/new.cht" "$T/root/cheats/MegaDrive/RA Test.cht"; }
ra_setup t66f
ra_token
ra_server; ra_helper
( GENPLUS_HOST_REALTIME=1 MAXFLIPS=2000 rarun "$T" "0:0;60:$L2UP;62:0;90:$L2DOWN;92:0;$(L2R2HOLD 120 160);$(QUITAT 800)" "" "$T/root/roms/RA Test.md" >"$T/rc.txt" ) &
GAME=$!
waitlog 'achievements loaded'
waitlog '\[emu\] frame'
secret_cheat
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && grep -q 'hardcore mode: cheats off' $T/root/logs/boot.log && grep -q '\[cheats\] taken out for hardcore mode' $T/root/logs/boot.log" "hardcore: the cheats are taken out of the game"
expect "[ \$(ra_req r=awardachievement a=104) = 0 ] && ! grep -q 'reloaded: 1 cheats' $T/root/logs/boot.log" "hardcore: a cheat added while the game runs (\$FF0013 = \$42) never reaches it: Secret room stays locked"
expect "grep -q 'save state 1: ok' $T/root/logs/boot.log && grep -q 'load state 1: refused, hardcore mode' $T/root/logs/boot.log && grep -q '\[osd\] Hardcore mode: loading states is off' $T/root/logs/boot.log" "hardcore: saving a state works, L2 + Down loads nothing and says why"
expect "grep -q '\[osd\] Hardcore mode: rewind is off' $T/root/logs/boot.log && ! grep -q 'rewind on' $T/root/logs/boot.log" "hardcore: L2 + R2 doesn't rewind, and says why"
expect "[ -s '$T/root/states/MegaDrive/RA Test.state1.ra' ]" "a state saved with RetroAchievements' progress beside it (.ra)"
nosan "$T"
ra_stop
# ... and the pause menu (not in real time: its presses are a frame apart): a state saved, then Cheat manager (Down
# seven times) and Load state (Up five times) say why they are off, and nothing loads
ra_setup t66fm
ra_token
ra_server; ra_helper
rc=$(rarun "$T" "0:0;60:$L2UP;62:0;$(PAUSE_DOWN 200 7);260:$CROSS;262:0;280:$UP;282:0;284:$UP;286:0;288:$UP;290:0;292:$UP;294:0;296:$UP;298:0;310:$CROSS;312:0;330:$CIRCLE;332:0;$(QUITAT 400)" "320" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'save state 1: ok' $T/root/logs/boot.log && grep -q '\[menu\] Hardcore mode: cheats are off' $T/root/logs/boot.log && grep -q '\[menu\] Hardcore mode: loading states is off' $T/root/logs/boot.log && ! grep -q 'load state 1 (\|load state 1: ok' $T/root/logs/boot.log" "hardcore: the pause menu's Cheat manager and Load state say so, and nothing loads"
nosan "$T"
ra_shot "$T/dump/flip00320.ppm" ra-14-pause-load-refused.png
ra_stop
# the same in softcore: the cheat reaches the game (Secret room unlocked, as softcore), states load, rewind works
ra_setup t66f2
ra_token
echo "ra_hardcore=0" >>"$T/root/genplus-ps5.ini"
ra_server; ra_helper
( GENPLUS_HOST_REALTIME=1 MAXFLIPS=2000 rarun "$T" "0:0;60:$L2UP;62:0;90:$L2DOWN;92:0;$(L2R2HOLD 120 160);$(QUITAT 600)" "" "$T/root/roms/RA Test.md" >"$T/rc.txt" ) &
GAME=$!
waitlog 'achievements loaded'
waitlog '\[emu\] frame'
secret_cheat
waitlog 'reloaded: 1 cheats'
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && [ \$(ra_req r=startsession h=0) = 1 ] && [ \$(ra_req r=awardachievement a=104 h=0) = 1 ]" "softcore: the same cheat reaches the game: Secret room unlocked as softcore"
expect "grep -q 'load state 1: ok' $T/root/logs/boot.log && grep -q 'progress restored from the state' $T/root/logs/boot.log && grep -q 'rewind on' $T/root/logs/boot.log" "softcore: a state loads, with its RetroAchievements progress; rewind works"
ra_stop
# hardcore turned on in a game: the game is reset; off again: no reset; states load again
ra_setup t66f3
ra_token
echo "ra_hardcore=0" >>"$T/root/genplus-ps5.ini"
ra_server; ra_helper
# pause -> Hardcore mode (10th row) on; resume; L2+Down refused; pause -> off; L2+Down loads
HC="$(PAUSE_DOWN 200 9);260:$CROSS;262:0;280:$CIRCLE;282:0"
HC2="$(PAUSE_DOWN 400 9);460:$CROSS;462:0;480:$CIRCLE;482:0"
rc=$(rarun "$T" "0:0;60:$L2UP;62:0;$HC;300:$L2DOWN;302:0;$HC2;500:$L2DOWN;502:0;$(QUITAT 600)" "270" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'hardcore on: the game is reset' $T/root/logs/boot.log && grep -q '\[emu\] reset' $T/root/logs/boot.log" "hardcore turned on in a game: the game is reset (RetroAchievements' rule)"
expect "grep -q 'load state 1: refused, hardcore mode' $T/root/logs/boot.log" "then no state loads"
expect "grep -q '\[ra\] hardcore off' $T/root/logs/boot.log && [ \$(grep -c 'the game is reset' $T/root/logs/boot.log) = 1 ] && grep -q 'load state 1: ok' $T/root/logs/boot.log" "turned off again: no reset, and a state loads"
expect "grep -q 'ra_hardcore=0' $T/root/genplus-ps5.ini" "the setting kept"
ra_shot "$T/dump/flip00270.ppm" ra-9-pause-menu-hardcore-on.png
ra_stop

# 66g: no server (no network): the game plays, one notification says achievements are unavailable
ra_setup t66g
ra_token
ra_helper
rc=$(rarun "$T" "0:0;$(B_HOLD 100 130);150:$L2UP;152:0;170:$L2DOWN;172:0;$(QUITAT 300)" "200" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && $CHECK $T/dump/flip00200.ppm 960 540 red >/dev/null" "offline: the game plays (exit 0, the picture at flip 200)"
expect "[ \$(ra_note 'Achievements unavailable | No connection to RetroAchievements') = 1 ] && [ \$(grep -c '\[ra\] notification' $T/root/logs/boot.log) = 1 ]" "offline: one notification, achievements unavailable (no connection)"
expect "grep -q 'load state 1: ok' $T/root/logs/boot.log && [ -s $T/root/retroachievements/login.txt ]" "offline: no hardcore restriction without achievements; the token kept for later"
ra_stop
# the server goes away during the game: the unlock waits (rc_client retries) and goes through when it is back
ra_setup t66g2
ra_token
ra_server; ra_helper
( GENPLUS_HOST_REALTIME=1 MAXFLIPS=3000 RA_CLOCK=8 rarun "$T" "0:0;$(B_HOLD 300 330);$(QUITAT 1500)" "" "$T/root/roms/RA Test.md" >"$T/rc.txt" ) &
GAME=$!
waitlog 'achievements loaded'
kill $RA_SRV 2>/dev/null; wait $RA_SRV 2>/dev/null; RA_SRV=
waitlog 'notification: RetroAchievements | Offline: unlocks will be sent'
expect "grep -q 'Offline: unlocks will be sent when the connection is back' $T/root/logs/boot.log" "the server gone: the unlock waits, and a notification says so"
ra_server
waitlog 'notification: RetroAchievements | Back online'
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && [ \$(ra_req r=awardachievement a=101) = 1 ] && grep -q 'Back online: the unlocks were sent' $T/root/logs/boot.log" "the server back: the unlock sent once, and said so"
ra_stop

# 66h: a helper on the app's port that doesn't know the request (an older build's): said plainly, the game plays
ra_setup t66h
ra_token
python3 - "$GENPLUS_HELPER_PORT" <<'PY' &
import socket, struct, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', int(sys.argv[1]))); s.listen(4); s.settimeout(40)
end = time.time() + 40
while time.time() < end:
    try:
        c, _ = s.accept()
    except OSError:
        break
    req = b''
    while len(req) < 0xA10:
        d = c.recv(0xA10 - len(req))
        if not d: break
        req += d
    if len(req) == 0xA10:
        magic, cmd, pid, ret = struct.unpack_from('<IiiI', req, 0)
        if cmd == 5:  # the jailbreak: yes; anything else: closed without a word, as 2.3.0's helper does
            out = bytearray(req); struct.pack_into('<i', out, 12, 0); out[16:18] = b'ok'; c.sendall(bytes(out))
    c.close()
PY
OLDH=$!
sleep 0.5
rc=$(rarun "$T" "0:0;$(QUITAT 200)" "150" "$T/root/roms/RA Test.md")
kill $OLDH 2>/dev/null; wait $OLDH 2>/dev/null
expect "[ $rc = 0 ] && $CHECK $T/dump/flip00150.ppm 960 540 red >/dev/null" "an older helper: the game plays"
expect "grep -q 'r=login2: an older helper' $T/root/logs/boot.log && [ \$(ra_note \"Achievements unavailable | Update the helper: send the GenesisPlusGXPS5-v$VER.elf payload.\") = 1 ]" "an older helper: the notification says to send the $VER payload"
stop_helpers

# 66i: an expired token: forgotten, and Settings says to log in again (no dialog at start); a login the server refused
# is off for the session: no notification at a game's start, the pause menu without the RetroAchievements rows
ra_setup t66i
ra_token tok-EXPIRED-000
ra_server; ra_helper
rc=$(rarun "$T" "0:0;100:$TRIANGLE;102:0;140:$UP;142:0;144:$UP;146:0;148:$UP;150:0;152:$UP;154:0;156:$UP;158:0;160:$UP;162:0;164:$UP;166:0;170:$CROSS;172:0;220:$CIRCLE;222:0;260:$CIRCLE;262:0;300:$OPTIONS;302:0;310:$CROSS;312:0" "")
expect "[ $rc = 0 ] && [ \$(ra_req r=login2 token_expired=True) = 1 ] && [ ! -e $T/root/retroachievements/login.txt ]" "an expired token: refused by the server, the saved login deleted"
expect "grep -q 'Settings, RetroAchievements: Not logged in | Your login has expired: log in again.' $T/root/logs/boot.log" "Settings, RetroAchievements says the login has expired"
ra_stop
ra_setup t66i2
ra_token tok-EXPIRED-000
ra_server; ra_helper
rc=$(rarun "$T" "0:0;$(QUITAT 200)" "" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && [ \$(ra_req r=login2 token_expired=True) = 1 ] && ! grep -q '\[ra\] notification' $T/root/logs/boot.log && grep -q 'pause menu (RetroAchievements rows: no)' $T/root/logs/boot.log" "a refused login: no notification at the game's start, no RetroAchievements rows in the pause menu"
ra_stop

# 66j: a zipped ROM and a ROM in a .7z are hashed by the ROM inside; a Master System and a Game Gear ROM by their file;
# the screens in Spanish are translated
ra_setup t66j
ra_token
python3 -c "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w',zipfile.ZIP_DEFLATED); z.write(sys.argv[2],'RA Test.md'); z.close()" "$T/root/roms/RA Test.zip" "$T/root/roms/RA Test.md"
rm -f "$T/root/roms/RA Test.md"
echo "language=1" >>"$T/root/genplus-ps5.ini"
ra_server; ra_helper
rc=$(GENPLUS_HOST_I18N_MISSING=$T/missing.txt rarun "$T" "0:0;$(B_HOLD 100 130);$(PAUSE_DOWN 290 8);340:$CROSS;342:0;380:$CIRCLE;382:0;400:$CIRCLE;402:0;$(QUITAT 560)" "" "$T/root/roms/RA Test.zip")
expect "[ $rc = 0 ] && [ \$(ra_req r=achievementsets m=$RA_HASH) = 1 ] && [ \$(ra_req r=awardachievement a=101) = 1 ] && grep -q 'hash $RA_HASH (the ROM in the archive)' $T/root/logs/boot.log" "a .zip: identified by the ROM inside (the same hash), and it unlocks"
expect "grep -q 'notification: Genesis RA Test | 0 de 4 logros desbloqueados | Modo hardcore' $T/root/logs/boot.log" "Spanish: the start notification translated"
expect "[ ! -s $T/missing.txt ] || ! grep -q -i 'achiev\|hardcore\|login\|helper\|leaderboard\|RetroAchievements' $T/missing.txt" "Spanish: no RetroAchievements text shown untranslated"
ra_stop
ra_setup t66j2
ra_token
# tests/7z/game.7z holds game.md, make_test_rom.py's ntsc Mega Drive ROM (its manifest's CRC-32)
cp tests/7z/game.7z "$T/root/roms/game.7z"
$ROM "$T/game.md" ntsc >/dev/null
MD7_HASH=$(md5of "$T/game.md")
$ROM "$T/root/roms/test.sms" ntsc >/dev/null
$ROM "$T/root/roms/test.gg" ntsc >/dev/null
SMS_HASH=$(md5of "$T/root/roms/test.sms"); GG_HASH=$(md5of "$T/root/roms/test.gg")
ra_server; ra_helper
for g in game.7z test.sms test.gg; do
	rc=$(rarun "$T" "0:0;$(QUITAT 200)" "" "$T/root/roms/$g")
	cp "$T/root/logs/boot.log" "$T/boot-$g.log"
done
expect "grep -q 'game.7z: hash $MD7_HASH (the ROM in the archive)' $T/boot-game.7z.log" "a .7z: identified by the ROM inside ($MD7_HASH)"
expect "grep -q 'test.sms: hash $SMS_HASH (' $T/boot-test.sms.log && grep -q 'test.gg: hash $GG_HASH (' $T/boot-test.gg.log" "a Master System and a Game Gear game: hashed by their file"
expect "grep -q 'notification: RetroAchievements | Unknown game: no achievements' $T/boot-test.sms.log" "a game the server doesn't know: said once, nothing else"
ra_stop

# 66k: a Sega CD disc (a .cue and a .chd of the same disc): identified by its first sector's first 512 bytes; its memory
# through the core's memory map (the 68000's RAM, PRG-RAM)
for kind in cue chd; do
	ra_setup t66k$kind
	ra_token
	mkdir -p "$T/root/bios"
	$ROM "$T/root/bios/bios_CD_U.bin" cdbioscheat >/dev/null
	$CD "$T/root/roms/RA CD.$kind" --region U >/dev/null
	ra_server; ra_helper
	rc=$(RA_CLOCK=60 rarun "$T" "0:0;$(QUITAT 600)" "" "$T/root/roms/RA CD.$kind")
	expect "[ $rc = 0 ] && grep -q 'running \"RA CD\" (Sega CD)' $T/root/logs/boot.log && grep -q 'RA CD.$kind: hash $RA_CD_HASH (Sega CD disc)' $T/root/logs/boot.log && [ \$(ra_req r=achievementsets m=$RA_CD_HASH) = 1 ]" "Sega CD ($kind): identified by its first sector ($RA_CD_HASH), as RetroAchievements does"
	expect "grep -q 'memory map: 2 descriptor(s)' $T/root/logs/boot.log && grep -q 'console 9 (Sega CD): .* (the core.s memory map)' $T/root/logs/boot.log" "Sega CD ($kind): its memory laid out from the core's memory map"
	expect "python3 -c \"import json,sys; sys.exit(0 if any(json.loads(l).get('m','').startswith('Colour 14 PRG ') for l in open('$T/ra-requests.jsonl')) else 1)\"" "Sega CD ($kind): rich presence reads the 68000's RAM (Colour 14: the stand-in BIOS's red) and PRG-RAM"
	nosan "$T"
	ra_stop
done

# 66l: Europe (PAL) is not allowed in hardcore: a game started with hardcore on runs as Auto (60 Hz here); with hardcore
# off it runs at 50 Hz, and hardcore can't be turned on in it (said so, no reset)
ra_setup t66l
ra_token
echo "region=2" >>"$T/root/genplus-ps5.ini"
ra_server; ra_helper
rc=$(rarun "$T" "0:0;$(QUITAT 300)" "" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'hardcore mode: the region Europe (PAL) is not allowed: Auto for this game' $T/root/logs/boot.log && grep -q 'running \"RA Test\" (Mega Drive), 59.9' $T/root/logs/boot.log" "hardcore: a game with Europe (PAL) chosen runs as Auto (60 Hz)"
expect "grep -q 'region=2' $T/root/genplus-ps5.ini" "... and the setting is kept"
ra_stop
ra_setup t66l2
ra_token
printf 'region=2\nra_hardcore=0\n' >>"$T/root/genplus-ps5.ini"
ra_server; ra_helper
rc=$(rarun "$T" "0:0;$(PAUSE_DOWN 200 9);260:$CROSS;262:0;280:$CIRCLE;282:0;$(QUITAT 400)" "" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'running \"RA Test\" (Mega Drive), 49.' $T/root/logs/boot.log && grep -q 'hardcore not turned on: The region is set to Europe (PAL)' $T/root/logs/boot.log && ! grep -q 'the game is reset' $T/root/logs/boot.log" "softcore with Europe (PAL): 50 Hz; hardcore can't be turned on in it (said so), the game isn't reset"
expect "grep -q 'ra_hardcore=0' $T/root/genplus-ps5.ini" "and the setting stays off"
ra_stop

# 66m: netplay: refused while hardcore applies (the Netplay screen says why); hardcore can't be turned on during a session
ra_setup t66m
ra_token
ra_server; ra_helper
rc=$(rarun "$T" "0:0;$(PAUSE_DOWN 200 10);280:$CROSS;282:0;300:$DOWN;302:0;304:$DOWN;306:0;308:$DOWN;310:0;312:$DOWN;314:0;316:$DOWN;318:0;340:$CROSS;342:0;380:$CIRCLE;382:0;400:$CIRCLE;402:0;$(QUITAT 560)" "350" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'can.t host: Hardcore mode is on: turn it off in the pause menu to play over the network.' $T/root/logs/boot.log" "hardcore: netplay is refused, and the Netplay screen says why"
ra_shot "$T/dump/flip00350.ppm" ra-10-netplay-refused.png
ra_stop

# 66n: a notification raised on the shelf is shown there: an unlock that waited for the server is sent while the player
# is back on the shelf, and "Back online" is drawn over it
ra_setup t66n
ra_token
ra_server; ra_helper
( GENPLUS_HOST_REALTIME=1 MAXFLIPS=3000 RA_CLOCK=8 rarun "$T" "0:0;40:$CROSS;42:0;$(B_HOLD 300 330);500:$L3R3;502:0;510:$UP;512:0;516:$UP;518:0;524:$CROSS;526:0;$(SHELFQUIT_AT 1500)" "$(seq -s, 560 30 1490)" >"$T/rc.txt" ) &
GAME=$!
waitlog 'achievements loaded'
kill $RA_SRV 2>/dev/null; wait $RA_SRV 2>/dev/null; RA_SRV=
waitlog 'notification: RetroAchievements | Offline'
waitlog 'Unloading game 4321'
ra_server
waitlog 'shown: RetroAchievements | Back online'
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && [ \$(ra_req r=awardachievement a=101) = 1 ]" "an unlock sent while the player is back on the shelf"
SHELF66=
for f in $(seq 560 30 1490); do
	d=$(printf '%s/dump/flip%05d.ppm' "$T" $f)
	[ -f "$d" ] && $CHECK "$d" 18 920 150 125 255 >/dev/null 2>&1 && { SHELF66=$d; break; }
done
expect "grep -q 'shown: RetroAchievements | Back online' $T/root/logs/boot.log && [ -n \"$SHELF66\" ]" "its \"Back online\" drawn on the shelf (a box at its bottom left)"
ra_shot "$SHELF66" ra-11-shelf-notification.png
rm -f "$T"/dump/*.ppm
ra_stop
# 66v: the notifications over the GPU's picture (the surface laid over it, premultiplied): the same boxes, the game under
# them
ra_setup t66v
ra_token
ra_server; ra_helper
rc=$(GENPLUS_HOST_GPU=1 rarun "$T" "0:0;$(B_HOLD 100 160);$(QUITAT 300)" "150" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'renderer: GPU' $T/root/logs/boot.log && [ \$(ra_note 'Press B') = 1 ]" "the GPU renderer: Press B unlocked"
expect "$CHECK $T/dump/flip00150.ppm 960 300 green >/dev/null && ! $CHECK $T/dump/flip00150.ppm 400 900 green >/dev/null 2>&1 && ! $CHECK $T/dump/flip00150.ppm 400 900 red >/dev/null 2>&1" "the GPU renderer: the notification boxes over the picture's bottom left, the game around them"
nosan "$T"
ra_shot "$T/dump/flip00150.ppm" ra-13-unlock-toast-gpu.png
ra_stop

# --- the login's and the requests' robustness (Snes9x PS5 2.11's reviews), with this app's helper
waitcount() { for i in $(seq 1 300); do [ "$(grep -c "$1" "$T/root/logs/boot.log" 2>/dev/null)" -ge "$2" ] && return 0; sleep 0.1; done; return 1; }
BACK_TO_LIST() { echo "$1:$L3R3;$(($1 + 2)):0;$(($1 + 10)):$UP;$(($1 + 12)):0;$(($1 + 16)):$UP;$(($1 + 18)):0;$(($1 + 24)):$CROSS;$(($1 + 26)):0"; }
OLD_HELPER_PY='
import socket, struct, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen(4); s.settimeout(40)
end = time.time() + 40
while time.time() < end:
    try:
        c, _ = s.accept()
    except OSError:
        break
    req = b""
    while len(req) < 0xA10:
        d = c.recv(0xA10 - len(req))
        if not d: break
        req += d
    if len(req) == 0xA10:
        magic, cmd, pid, ret = struct.unpack_from("<IiiI", req, 0)
        if cmd == 5:  # the jailbreak: yes; anything else: closed without a word, as an older helper does
            out = bytearray(req); struct.pack_into("<i", out, 12, 0); out[16:18] = b"ok"; c.sendall(bytes(out))
    c.close()
'

# 66o: the helper answers every RetroAchievements request, even one it refuses: an app it doesn't know is refused with a
# reason (not taken for an older helper), and a body cut short is answered as a network problem
ra_setup t66o
ra_token
ra_server
GENPLUS_HOST_JB_TITLE=PPSA99203 GENPLUS_RA_TEST_HOST=$RA_HOST GENPLUS_PS5_ROOT=$T/root ASAN_OPTIONS=detect_leaks=0 timeout 150 "$HELPER" >"$T/helper.txt" 2>&1 &
RA_HLP=$!
waitfor "$T/root/logs/helper.log" "listening" || sleep 1
rc=$(rarun "$T" "0:0;$(QUITAT 200)" "" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && grep -q 'RetroAchievements request refused: not our app' $T/root/logs/helper.log && grep -q 'r=login2: refused 0.*not Genesis Plus GX PS5' $T/root/logs/boot.log && ! grep -q 'an older helper\|Update the helper' $T/root/logs/boot.log" "a request from another app: answered \"refused\", not taken for an older helper"
ra_stop
ra_setup t66o2
ra_server; ra_helper
CUT=$(python3 - "$GENPLUS_HELPER_PORT" "$RA_HOST/dorequest.php" <<'PY'
import os, socket, struct, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=20)
req = bytearray(0xA10)
struct.pack_into("<IiiI", req, 0, 0xDEADBEEF, 8, os.getpid(), 100)  # a body of 100 bytes announced
url = sys.argv[2].encode(); req[16:16 + len(url)] = url
ua = b"GenesisPlusGXPS5/test"; req[16 + 0x500:16 + 0x500 + len(ua)] = ua
s.sendall(bytes(req) + b"r=login2&u=")  # 11 of them, then the end
s.shutdown(socket.SHUT_WR)
a = b""
while len(a) < 0xA10:
    d = s.recv(0xA10 - len(a))
    if not d: break
    a += d
print(struct.unpack_from("<i", a, 12)[0] if len(a) == 0xA10 else "closed", a[16 + 0x500:].split(b"\0")[0].decode() if len(a) == 0xA10 else "")
PY
)
expect "[ \"$CUT\" = '-1 the request was cut short' ]" "a body cut short: answered (kRaNetwork, \"the request was cut short\"), not just closed (got: $CUT)"
ra_stop

# 66p: the app started with a helper on its port that doesn't know the request (an older build's); the player sends the
# 2.4.0 payload while it runs: the saved token is tried again by itself (on the shelf) and goes through
ra_setup t66p
ra_token
python3 -c "$OLD_HELPER_PY" "$GENPLUS_HELPER_PORT" &
OLDH=$!
sleep 0.5
( GENPLUS_HOST_RA_RETRY_S=2 GENPLUS_HOST_REALTIME=1 MAXFLIPS=1500 rarun "$T" "0:0;$(SHELFQUIT_AT 1300)" "" >"$T/rc.txt" ) &
GAME=$!
waitlog 'r=login2: an older helper'
kill $OLDH 2>/dev/null; wait $OLDH 2>/dev/null
ra_server; ra_helper
waitlog 'logged in as Tester'
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && grep -q 'r=login2: an older helper' $T/root/logs/boot.log && grep -q 'logged in as Tester' $T/root/logs/boot.log && [ \$(ra_req r=login2 token_ok=True) = 1 ]" "an older helper, then the 2.4.0 one: the saved token is tried again and goes through"
ra_stop

# 66q: booted with the server out of reach; it is back before the game starts: the game's start tries the saved token at
# once (no wait for the next retry), and the game is a hardcore session from its first frame. That login answers 3 s
# late: a state saved and loaded meanwhile is refused (the hardcore rules hold while the login is under way)
ra_setup t66q
ra_token
python3 - "$T/ra.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1])); c["delay_first"] = {"login2": 3}; json.dump(c, open(sys.argv[1], "w"))
PY
ra_helper
( GENPLUS_HOST_RA_RETRY_S=60 GENPLUS_HOST_REALTIME=1 MAXFLIPS=1800 rarun "$T" "0:0;600:$CROSS;602:0;640:$L2UP;642:0;680:$L2DOWN;682:0;$(B_HOLD 900 960);$(BACK_TO_LIST 1200);$(SHELFQUIT_AT 1500)" "" >"$T/rc.txt" ) &
GAME=$!
waitlog 'login failed'
ra_server
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && grep -q 'the saved login is tried again for this game' $T/root/logs/boot.log && grep -q 'logged in as Tester' $T/root/logs/boot.log" "booted offline, the server back: the game's start tries the saved token again at once"
expect "[ \$(ra_req r=achievementsets m=$RA_HASH) = 1 ] && [ \$(ra_req r=startsession g=4321 h=1) = 1 ] && [ \$(ra_req r=awardachievement a=101 h=1) = 1 ] && ! grep -q 'softcore for this game' $T/root/logs/boot.log" "the set loads behind the login: a hardcore session from the start, the unlock hardcore"
expect "grep -q 'pause menu (RetroAchievements rows: yes, hardcore: on)' $T/root/logs/boot.log" "the pause menu's Hardcore row says On"
expect "awk '/the saved login is tried again for this game/{p=1} /logged in as Tester/{p=0} p' $T/root/logs/boot.log | grep -q 'load state 1: refused, hardcore mode'" "while that login is still under way, the hardcore rules already hold: a state load is refused"
ra_stop

# 66r: a slow server is not an old helper. The first login answer comes after the app's timeout (1 s here): the network
# is said to be down (not "update the helper"), the token is kept and tried again by itself, and once it is in, the
# game's set loads (that game softcore: it started without it); the first unlock's answer is slow too, and it arrives
ra_setup t66r
ra_token
python3 - "$T/ra.json" <<'PY'
import json, sys
c = json.load(open(sys.argv[1])); c["delay_first"] = {"login2": 3, "awardachievement": 3}; json.dump(c, open(sys.argv[1], "w"))
PY
ra_server; ra_helper
rc=$(GENPLUS_HOST_RA_TIMEOUT=1 GENPLUS_HOST_RA_RETRY_S=2 GENPLUS_HOST_REALTIME=1 MAXFLIPS=2400 rarun "$T" "0:0;$(B_HOLD 700 760);$(QUITAT 1200)" "1207" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && ! grep -q 'an older helper\|Update the helper' $T/root/logs/boot.log" "a slow server: never taken for an older helper"
expect "[ \$(ra_req r=login2) -ge 2 ] && grep -q 'logged in as Tester' $T/root/logs/boot.log && [ -s $T/root/retroachievements/login.txt ]" "a slow server: the token login is tried again by itself and goes through"
expect "[ \$(ra_req r=achievementsets m=$RA_HASH) = 1 ] && [ \$(ra_note 'Genesis RA Test | 0 of 4 achievements unlocked') = 1 ]" "then the game's set is loaded, in the game that was already running"
expect "[ \$(ra_req r=awardachievement a=101) -ge 1 ] && grep -q 'Achievement 101 awarded' $T/root/logs/boot.log" "a slow answer to the unlock: tried again, the unlock arrives"
expect "grep -q 'softcore for this game: it started without it' $T/root/logs/boot.log && [ \$(ra_req r=awardachievement a=101 h=1) = 0 ] && [ \$(ra_req r=awardachievement a=101 h=0) -ge 1 ]" "a set that came after the game started (states and cheats were allowed meanwhile): that game counts as softcore"
expect "grep -q 'pause menu (RetroAchievements rows: yes, hardcore: on (next game))' $T/root/logs/boot.log" "and the pause menu's Hardcore row says so: On (next game)"
ra_shot "$T/dump/flip01207.ppm" ra-12-pause-menu-next-game.png
ra_stop

# 66s: a damaged badge in the cache is never there for good: a file that isn't a PNG is fetched again; one that looks
# like a PNG but doesn't decode is fetched again once the decoding fails
ra_setup t66s
ra_token
mkdir -p "$T/root/retroachievements/badges"
printf '\x89PNGjunk' >"$T/root/retroachievements/badges/00101.png"
python3 - "$T/root/retroachievements/badges/00102.png" <<'PY'
import struct, sys, zlib
ihdr = struct.pack(">IIBBBBB", 64, 64, 8, 6, 0, 0, 0)
chunk = struct.pack(">I", 13) + b"IHDR" + ihdr + struct.pack(">I", zlib.crc32(b"IHDR" + ihdr))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk + b"\0\0\0\x10IDATnot-a-deflate-stream" + b"\0" * 8)
PY
ra_server; ra_helper
rc=$(rarun "$T" "0:0;$(B_HOLD 100 130);$(QUITAT 700)" "" "$T/root/roms/RA Test.md")
png_ok() { python3 -c "import sys; d=open(sys.argv[1],'rb').read(); sys.exit(0 if d[:8]==b'\x89PNG\r\n\x1a\n' and d[12:16]==b'IHDR' and b'IEND' in d else 1)" "$1"; }
expect "[ $rc = 0 ] && [ \$(ra_req get=/Badge/00101.png) = 1 ] && png_ok $T/root/retroachievements/badges/00101.png && grep -q 'the cached .*00101.png is not a picture: fetched again' $T/root/logs/boot.log && ! grep -q 'badge 00101: the cached picture doesn.t decode' $T/root/logs/boot.log" "a cached badge that isn't a PNG: not used (no decoding tried), fetched again and replaced"
expect "[ \$(ra_req r=awardachievement a=102) = 1 ] && grep -q 'badge 00102: the cached picture doesn.t decode: fetched again' $T/root/logs/boot.log && [ \$(ra_req get=/Badge/00102.png) = 1 ] && png_ok $T/root/retroachievements/badges/00102.png" "a cached badge that doesn't decode: fetched again and replaced"
ra_stop

# 66t: logged in at the start; the server lost before the game starts, so its set can't be had; the server back: the set
# is asked for again by itself, and that game counts as softcore (states and cheats were allowed meanwhile)
ra_setup t66t
ra_token
ra_server; ra_helper
( GENPLUS_HOST_RA_RETRY_S=2 GENPLUS_HOST_REALTIME=1 MAXFLIPS=1800 rarun "$T" "0:0;300:$CROSS;302:0;$(B_HOLD 1100 1160);$(BACK_TO_LIST 1400);$(SHELFQUIT_AT 1600)" "" >"$T/rc.txt" ) &
GAME=$!
waitlog 'logged in as Tester'
kill $RA_SRV 2>/dev/null; wait $RA_SRV 2>/dev/null; RA_SRV=
waitlog 'achievements could not be loaded'
waitcount 'set is asked for again in' 2 # (the first retry fails too, so its failure isn't said again)
ra_server
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && [ \$(grep -c 'the game.s set is asked for again in' $T/root/logs/boot.log) -ge 2 ] && grep -q 'its request had failed; softcore for this game' $T/root/logs/boot.log && [ \$(ra_req r=achievementsets m=$RA_HASH) = 1 ] && [ \$(ra_note 'Genesis RA Test | 0 of 4 achievements unlocked') = 1 ]" "logged in, the game's set lost to the network: asked for again by itself once the server is back"
expect "[ \$(ra_req r=awardachievement a=101 h=0) -ge 1 ] && [ \$(ra_req r=awardachievement a=101 h=1) = 0 ] && [ \$(ra_note 'Achievements unavailable') = 1 ]" "that game counts as softcore; \"unavailable\" said once, not at each retry"
ra_stop

# 66u: no saved-token retry starts while the player types a login: the saved login failed (no server), the server is back
# once Settings is open, the retry (8 s after the failure) falls due while the keyboard is open; the password login then
# goes through, alone
ra_setup t66u
ra_token
ra_helper
PAD=$(printf 'frame 70\npress TRIANGLE\nframe 110\npress UP 7\nwait 30\npress CROSS\nframe 230\npress DOWN\npress CROSS\nframe 270\ntype Tester\npress OPTIONS\nframe 390\ntype %s\nframe 680\npress OPTIONS\nframe 800\npress CIRCLE\nframe 860\npress CIRCLE\nframe 900\npress OPTIONS\nframe 910\npress CROSS\n' "$RA_PASS" | python3 tests/osk_pad.py 2>/dev/null)
( GENPLUS_HOST_RA_RETRY_S=8 GENPLUS_HOST_REALTIME=1 MAXFLIPS=1200 rarun "$T" "$PAD" "" >"$T/rc.txt" ) &
GAME=$!
waitlog 'Settings, RetroAchievements:'
ra_server
wait $GAME
expect "[ \"\$(cat $T/rc.txt)\" = 0 ] && grep -q 'login keyboard open' $T/root/logs/boot.log && [ \$(awk '/login keyboard open/{p=1} /login keyboard closed/{p=0} p' $T/root/logs/boot.log | grep -c 'with the saved token') = 0 ]" "the login keyboard open: no saved-token login starts while the player types"
expect "grep -q 'logging in as Tester with a password' $T/root/logs/boot.log && [ \$(ra_req r=login2 u=Tester password_ok=True) = 1 ] && grep -q 'Settings, RetroAchievements: Tester (1234 points)' $T/root/logs/boot.log && ! grep -q 'password login refused' $T/root/logs/boot.log" "then the password login goes through, alone"
ra_stop

# 66w (2.6.0): hardcore with run-ahead 2: RetroAchievements sees the real frames only (the frames run ahead are undone, not
# the game's): B held 85 frames unlocks Press B, not Hold on (100 frames held: 255 if the frames ahead counted)
ra_setup t66w
echo "runahead=2" >>"$T/root/genplus-ps5.ini"
ra_token
ra_server; ra_helper
rc=$(RA_CLOCK=60 rarun "$T" "0:0;$(B_HOLD 100 185);$(QUITAT 330)" "" "$T/root/roms/RA Test.md")
expect "[ $rc = 0 ] && [ \$(ra_req r=startsession g=4321 h=1) = 1 ] && grep -q '\[emu\] run-ahead: 2 frame(s)\$' $T/root/logs/boot.log" "hardcore with run-ahead 2 on (allowed, as in RetroArch: no state of the player's is loaded)"
expect "[ \$(ra_req r=awardachievement a=101 h=1) = 1 ] && [ \$(ra_req r=awardachievement a=102 h=1) = 1 ]" "  B held: Press B; 200 frames: Battery check"
expect "[ \$(ra_req r=awardachievement a=103) = 0 ]" "  B held 85 frames doesn't unlock Hold on (100 frames): the frames run ahead are not counted"
nosan "$T"
ra_stop

# 66z (2.5.0): a 32X game, on PicoDrive: identified by its file's hash, its memory as RetroArch reads it from PicoDrive (the
# 68000's RAM, then the 32X's SDRAM at RA $010000): the test ROM keeps B in $FF0010 (RA $0010: the 68000's RAM swapped in
# pairs, as Genesis Plus GX keeps it) and $5A5A at SDRAM $06000100
T=$(newroot t66z)
$ROM "$T/root/roms/RA32.32x" >/dev/null
RA_HASH=$(md5of "$T/root/roms/RA32.32x")
python3 - "$RA_HASH" "$T/ra.json" "$RA_PASS" "$RA_TOKEN" <<'PY'
import json, sys
h, out, password, token = sys.argv[1:5]
ach = lambda i, t, d, p, m: {"ID": i, "Title": t, "Description": d, "Flags": 3, "Points": p, "MemAddr": m, "Author": "test",
                            "BadgeName": "%05d" % i, "Created": 1367266583, "Modified": 1376929305}
game = {"Success": True, "GameId": 4323, "Title": "Genesis RA Test 32X", "ConsoleId": 10, "ImageIconUrl": "http://127.0.0.1/Images/1.png",
        "RichPresenceGameId": 4323, "RichPresencePatch": "",
        "Sets": [{"AchievementSetId": 97, "GameId": 4323, "Title": None, "Type": "core", "ImageIconUrl": "http://127.0.0.1/Images/1.png",
                  "Achievements": [ach(121, "Press B", "Hold B (the 68000's RAM)", 5, "0xH0010=1"),
                                   ach(122, "SH-2 at work", "The SH-2's SDRAM word, with B held", 5, "0xH010100=90_0xH010101=90_0xH0010=1"),
                                   ach(123, "Nothing", "Never", 5, "0xH010102=90")],
                  "Leaderboards": []}]}
json.dump({"user": "Tester", "password": password, "token": token, "expired_token": "tok-EXPIRED-000",
           "games": {h: game}, "unlocked_hardcore": []}, open(out, "w"))
PY
ra_token
ra_server; ra_helper
rc=$(RA_CLOCK=60 rarun "$T" "0:0;$(B_HOLD 150 200);$(QUITAT 330)" "" "$T/root/roms/RA32.32x")
expect "[ $rc = 0 ] && [ \$(ra_req r=achievementsets m=$RA_HASH) = 1 ] && [ \$(ra_req r=startsession g=4323 h=1) = 1 ]" "RetroAchievements: the 32X game identified by its file's hash, a hardcore session started"
expect "grep -q 'console 10 (Sega 32X): 4 memory region(s), 393216 bytes (the core' $T/root/logs/boot.log" "  its memory as RetroArch lays it over PicoDrive's memory map: the 68000's 64 KiB RAM, the 32X's 256 KiB SDRAM, the cartridge RAM's 64 KiB"
expect "[ \$(ra_req r=awardachievement a=121 h=1) = 1 ] && [ \$(ra_req r=awardachievement a=122 h=1) = 1 ] && [ \$(ra_req r=awardachievement a=123) = 0 ]" "  B held unlocks the 68000-RAM achievement and the one that also needs the SH-2's \$5A5A in the SDRAM (an achievement true from the start waits to be false first); the third stays locked"
nosan "$T"
ra_stop
fi

if want 67; then
echo "== 67. 32X (2.5.0, genplusgxPS5#5): PicoDrive runs a .32x game (the 68000 and both SH-2s, the 32X's frame buffer and palette, the pad), quick save and load; a 32X ROM named .bin and one in a .zip; the shelf's 32X tab; from a 32X game back to a Mega Drive game; cheats and rewind (RetroAchievements: group 66)"
picw() { python3 -c "
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert('RGB'); row = [im.getpixel((x, 540)) for x in range(im.size[0])]
xs = [x for x, p in enumerate(row) if sum(p) > 30]; print(xs[-1] - xs[0] + 1 if xs else 0)" "$1"; } # the picture's width on line 540
T=$(newroot t67)
$ROM "$T/root/roms/test.32x" >/dev/null
rc=$(GENPLUS_HOST_AUDIO_DUMP=$T/audio.raw run "$T" "0:0;100:$CROSS;140:0;200:$L2UP;205:0;220:$L2DOWN;222:0;$(QUITAT 260)" "90,130,240" "$T/root/roms/test.32x")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "python3 $PWD/tests/check_tone.py $T/audio.raw 998.7 998.7 --min-snr 4 >$T/tone.txt" "the PSG's 998.7 Hz on both channels, in tune (PicoDrive's 44.1 kHz sound resampled to 48 kHz; a square wave: its harmonics count as noise)"
sed 's/^/    /' $T/tone.txt
expect "grep -q '\[emu\] PicoDrive 2.05.* ready' $T/root/logs/boot.log" "PicoDrive started for the 32X game"
expect "grep -q 'running \"test\" (32X), 60.0.*; core PicoDrive' $T/root/logs/boot.log" "a 60 Hz 32X game (PicoDrive's 60.000), on PicoDrive"
expect "$CHECK $T/dump/flip00090.ppm 960 270 blue >/dev/null" "the top half blue: the master SH-2 drew it in the 32X's frame buffer"
expect "$CHECK $T/dump/flip00090.ppm 960 810 red >/dev/null" "the bottom half red (palette colour 2)"
expect "$CHECK $T/dump/flip00130.ppm 960 810 green >/dev/null && $CHECK $T/dump/flip00130.ppm 960 270 blue >/dev/null" "Cross -> the 68000 reads B, the SH-2 sees it in the communication port -> green"
expect "[ -f $T/root/states/32X/test.state1 ] && grep -q 'save state 1: ok' $T/root/logs/boot.log && grep -q 'load state 1: ok' $T/root/logs/boot.log" "L2 + Up / L2 + Down: states/32X/test.state1 saved and loaded"
expect "$CHECK $T/dump/flip00240.ppm 960 270 blue >/dev/null && $CHECK $T/dump/flip00240.ppm 960 810 red >/dev/null" "  the game runs on after the load"
nosan "$T"
# a 32X ROM named .bin (its header: "MARS CHECK MODE"), and one inside a .zip
T=$(newroot t67b)
$ROM "$T/root/roms/test.32x" >/dev/null
mv "$T/root/roms/test.32x" "$T/root/roms/marsbin.bin"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/marsbin.bin")
expect "[ $rc = 0 ] && grep -q 'marsbin.bin has a 32X header: a 32X game' $T/root/logs/boot.log && grep -q 'running \"marsbin\" (32X).*; core PicoDrive' $T/root/logs/boot.log && $CHECK $T/dump/flip00090.ppm 960 270 blue >/dev/null" "a .bin with a 32X header: PicoDrive runs it"
$ROM "$T/root/roms/inner.32x" >/dev/null
python3 -c "import zipfile; z=zipfile.ZipFile('$T/root/roms/zipped.zip','w'); z.write('$T/root/roms/inner.32x','inner.32x'); z.close()"
rm "$T/root/roms/inner.32x"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/zipped.zip")
expect "[ $rc = 0 ] && grep -q 'running \"zipped\" (32X).*; core PicoDrive' $T/root/logs/boot.log && $CHECK $T/dump/flip00090.ppm 960 270 blue >/dev/null" "a .32x inside a .zip: PicoDrive runs it"
nosan "$T"
# the shelf: the 32X's folder and tab; a 32X game, back to the list, a Mega Drive game on Genesis Plus GX, back again, the
# 32X game once more (PicoDrive loaded a second time in one run, after Genesis Plus GX ran)
T=$(newroot t67c)
mkdir -p "$T/root/roms/32X" "$T/root/roms/MegaDrive"
$ROM "$T/root/roms/32X/Alpha.32x" >/dev/null
$ROM "$T/root/roms/MegaDrive/Beta.md" ntsc >/dev/null
LEFT=80 # the pad's Left (Up 10, Right 20, Down 40)
BACK() { echo "$1:$L3R3;$(($1 + 2)):0;$(($1 + 10)):$UP;$(($1 + 12)):0;$(($1 + 14)):$UP;$(($1 + 16)):0;$(($1 + 20)):$CROSS;$(($1 + 22)):0"; } # to the shelf
rc=$(run "$T" "0:0;40:$CROSS;42:0;$(BACK 150);200:$RIGHT;202:0;220:$CROSS;222:0;$(BACK 330);380:$LEFT;382:0;400:$CROSS;402:0;$(QUITAT 510)" "30,120,300,480")
expect "[ $rc = 0 ]" "exit code 0 (got $rc)"
expect "grep -q 'roms/32X/Alpha.32x \[32x\]' $T/root/logs/boot.log" "roms/32X/Alpha.32x listed as a 32X game"
expect "md_emblem $T/dump/flip00030.ppm" "its card (no cover): the Mega Drive pad's three buttons, as the 32X uses that pad"
expect "$CHECK $T/dump/flip00120.ppm 960 270 blue >/dev/null && grep -q 'running \"Alpha\" (32X).*; core PicoDrive' $T/root/logs/boot.log" "the 32X game started from the shelf runs on PicoDrive"
expect "$CHECK $T/dump/flip00300.ppm 960 540 red >/dev/null && grep -q 'running \"Beta\" (Mega Drive).*; core Genesis Plus GX' $T/root/logs/boot.log" "then the Mega Drive game, on Genesis Plus GX"
expect "$CHECK $T/dump/flip00480.ppm 960 270 blue >/dev/null && $CHECK $T/dump/flip00480.ppm 960 810 red >/dev/null && [ \$(grep -c 'running \"Alpha\" (32X).*; core PicoDrive' $T/root/logs/boot.log) = 2 ] && [ \$(grep -c '\[emu\] PicoDrive 2.05.* ready' $T/root/logs/boot.log) = 1 ]" "and the 32X game again: PicoDrive, started once, runs it after Genesis Plus GX"
W32=$(picw $T/dump/flip00120.ppm); WMD=$(picw $T/dump/flip00300.ppm)
echo "    the 32X picture $W32 px wide, the Mega Drive one $WMD px"
expect "[ $W32 -ge 1395 ] && [ $W32 -le 1415 ] && [ \$(( (W32 - WMD) * 100 / WMD )) = 0 ] && [ \$(( (WMD - W32) * 100 / WMD )) = 0 ]" "the 32X picture has the Mega Drive picture's shape (Genesis Plus GX's NTSC aspect: about 1405 px of 1920, within 1%)"
nosan "$T"
# a 32X ROM named .bin/.md in roms/MegaDrive is listed under 32X, as it runs: by its CRC (a 32X dump's, named from the
# 32X list), by its header (a dump no table knows), or by its header when No-Intro gives a Mega Drive and a 32X game the
# same name; a Mega Drive ROM with that name stays a Mega Drive game
T=$(newroot t67f)
mkdir -p "$T/root/roms/MegaDrive"
$ROM "$T/root/roms/MegaDrive/ab.bin" s32x >/dev/null
python3 tests/forge_crc.py "$T/root/roms/MegaDrive/ab.bin" $(grep -P "^32x\t[0-9A-F]{8}\tAfter Burner Complete \(Japan, USA\) \(En\)$" frontend/data/nointro.tsv | cut -f2) >/dev/null
$ROM "$T/root/roms/MegaDrive/mars.bin" s32x >/dev/null
$ROM "$T/root/roms/MegaDrive/Primal Rage (USA, Europe).md" s32x >/dev/null
$ROM "$T/root/roms/MegaDrive/Primal Rage (USA, Europe).bin" ntsc >/dev/null
# a 32X ROM whose header has no title (only the 32X's mark), and a Mega Drive ROM whose CRC is a 32X extra-table dump's
$ROM "$T/root/roms/MegaDrive/notitle.bin" s32x >/dev/null
python3 -c "import sys; f = open(sys.argv[1], 'r+b'); f.seek(0x120); f.write(b'\\0' * 0x60); f.close()" "$T/root/roms/MegaDrive/notitle.bin"
$ROM "$T/root/roms/MegaDrive/md240p.bin" ntsc >/dev/null
python3 tests/forge_crc.py "$T/root/roms/MegaDrive/md240p.bin" $(grep -P "^32x\t[0-9A-F]{8}\t240p Test Suite \(World\) \(Program\) \(Aftermarket\) \(Unl\)$" frontend/data/extra-crc.tsv | cut -f2 | head -1) >/dev/null
rc=$(run "$T" "0:0;$(SHELFQUIT_AT 60)" "")
expect "[ $rc = 0 ] && grep -q 'roms/MegaDrive/ab.bin \[32x\] -> \"After Burner Complete (Japan, USA) (En)\"' $T/root/logs/boot.log" "a .bin whose CRC is a 32X dump's: listed as 32X, with its No-Intro name"
expect "grep -q 'roms/MegaDrive/mars.bin \[32x\]' $T/root/logs/boot.log" "a .bin no table knows, with a 32X header: listed as 32X"
expect "grep -q 'roms/MegaDrive/Primal Rage (USA, Europe).md \[32x\] -> \"Primal Rage (USA, Europe)\"' $T/root/logs/boot.log && grep -q 'roms/MegaDrive/Primal Rage (USA, Europe).bin \[md\] -> \"Primal Rage (USA, Europe)\"' $T/root/logs/boot.log" "a name both lists have: the 32X ROM listed as 32X, the Mega Drive ROM as Mega Drive"
expect "grep -q 'roms/MegaDrive/notitle.bin \\[32x\\]' $T/root/logs/boot.log" "a 32X ROM whose header has no title: listed as 32X (by the 32X's mark, as it loads)"
expect "grep -q 'roms/MegaDrive/md240p.bin \\[md\\]' $T/root/logs/boot.log" "a Mega Drive ROM whose CRC is a 32X extra dump's: stays a Mega Drive game (the extra table needs the 32X header)"
nosan "$T"
# PAL: a 32X game and a Mega Drive game with the region set to Europe: 50 Hz, and the same shape (Genesis Plus GX's PAL
# aspect, which PicoDrive's own TV shape doesn't give)
T=$(newroot t67g)
echo "region=2" >>"$T/root/genplus-ps5.ini"
$ROM "$T/root/roms/pal32.32x" >/dev/null
$ROM "$T/root/roms/palmd.md" pal >/dev/null
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/pal32.32x")
expect "[ $rc = 0 ] && grep -q 'running \"pal32\" (32X), 50.0.*; core PicoDrive' $T/root/logs/boot.log" "a 32X game in Europe (PAL): 50 Hz"
mv "$T/dump/flip00090.ppm" "$T/dump/pal32.ppm"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/palmd.md")
W32=$(picw $T/dump/pal32.ppm); WMD=$(picw $T/dump/flip00090.ppm)
echo "    PAL: the 32X picture $W32 px wide, the Mega Drive one $WMD px"
expect "[ $rc = 0 ] && [ $WMD -gt 1500 ] && [ \$(( (W32 - WMD) * 100 / WMD )) = 0 ] && [ \$(( (WMD - W32) * 100 / WMD )) = 0 ]" "  the same shape as the PAL Mega Drive game's (within 1%)"
nosan "$T"
# cheats on a 32X game (PicoDrive's own patching): a ROM code that makes the 68000 report B held -> green without Cross;
# rewind (L2 + R2) on PicoDrive's states
T=$(newroot t67e)
$ROM "$T/root/roms/cheat32.32x" >/dev/null
OFF=$(python3 -c "import sys; print('%06X' % open(sys.argv[1], 'rb').read().index(bytes.fromhex('720008000004')))" "$T/root/roms/cheat32.32x")
mkdir -p "$T/root/cheats/32X"
printf 'cheats = 1\ncheat0_desc = "Always B"\ncheat0_code = "%s:7201"\ncheat0_enable = true\n' "$OFF" >"$T/root/cheats/32X/cheat32.cht"
rc=$(run "$T" "0:0;$(QUITAT 120)" "90" "$T/root/roms/cheat32.32x")
expect "[ $rc = 0 ] && grep -q '\[cheats\] 1 on (1 codes)' $T/root/logs/boot.log && $CHECK $T/dump/flip00090.ppm 960 810 green >/dev/null && $CHECK $T/dump/flip00090.ppm 960 270 blue >/dev/null" "a cheat in cheats/32X/ ($OFF:7201, moveq #1,d1): PicoDrive patches the ROM, B reads as held -> green with no button"
rm "$T/root/cheats/32X/cheat32.cht"
rc=$(GENPLUS_HOST_REALTIME=1 run "$T" "0:0;100:$L2R2;140:0;$(QUITAT 220)" "200" "$T/root/roms/cheat32.32x")
expect "[ $rc = 0 ] && grep -q 'rewind on' $T/root/logs/boot.log && grep -q 'rewind off' $T/root/logs/boot.log && $CHECK $T/dump/flip00200.ppm 960 810 red >/dev/null" "L2 + R2 held: a 32X game rewinds (PicoDrive's states), then runs on"
# netplay: the Netplay screen (pause menu, Down 8) says it isn't available for 32X games, and Host a game is refused
NPAD="0:0;100:$L3R3;102:0;$(printf 'frame 120\npress DOWN 8\npress CROSS\nwait 10\npress DOWN 5\npress CROSS\nwait 20\npress CIRCLE\nwait 10\npress CIRCLE\n' | python3 tests/osk_pad.py 2>/dev/null)"
rc=$(run "$T" "$NPAD;$(QUITAT 400)" "" "$T/root/roms/cheat32.32x")
expect "[ $rc = 0 ] && grep -q \"can't host: Netplay is not available for 32X games.\" $T/root/logs/boot.log && ! grep -q '\[netplay\] hosting' $T/root/logs/boot.log" "netplay in a 32X game: refused, and the Netplay screen says why"
nosan "$T"
fi

if want 68; then
echo "== 68. run-ahead (2.6.0): Settings' Run-ahead runs 1 to 3 frames ahead of the one shown, so a press shows that many frames sooner; the game plays on exactly as without it (the same memory, states and sound, byte for byte, with the YM2612 and the PSG playing, and an MD+ game's CD music); a 32X game (PicoDrive), its PWM sound included; fewer frames ahead for a game they don't fit in time; rewind with it on; a game's own setting; the Game Gear LCD ghosting only on Game Gear games"
fl() { printf "%s/dump/flip%05d.ppm" "$1" "$2"; }
pix() { python3 -c "
import sys
d = open(sys.argv[1], 'rb').read(); p = d.split(b'\\n', 3); w, h = map(int, p[1].split()); o = (int(sys.argv[3]) * w + int(sys.argv[2])) * 3
print(*p[3][o:o + 3])" "$@"; }
pure() { python3 -c "import sys; sys.exit(not all(int(v) < 30 or int(v) > 200 for v in sys.argv[1:]))" $(pix "$1" 960 540); } # 0 or full
tones() { python3 -c "
import sys
d = dict(kv.split('=') for kv in sys.argv[1:]); sys.exit(not (int(d['440.1']) > 2000 and int(d['998.7']) > 1000 and int(d['700']) < 100))" $1; }
export GENPLUS_HOST_RUNAHEAD_BUDGET_MS=1000 # here no game gets fewer frames ahead (the sanitizer build is slower), but in 68e
# 68a: a game that answers the pad 3 frames late (Cross from flip 100 to 140): with run-ahead N, N frames sooner
for n in 0 1 2 3; do
	T=$(newroot t68a$n)
	echo "runahead=$n" >>"$T/root/genplus-ps5.ini"
	$ROM "$T/root/roms/lag.md" lag3 >/dev/null
	on=$((103 - n)); off=$((143 - n))
	rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "$((on - 1)),$on,$((off - 1)),$off" "$T/root/roms/lag.md")
	expect "[ $rc = 0 ] && grep -q '\[emu\] run-ahead: $n frame(s)\$' $T/root/logs/boot.log && $CHECK $(fl $T $((on - 1))) 960 540 red >/dev/null && $CHECK $(fl $T $on) 960 540 green >/dev/null" "run-ahead $n: Cross pressed at flip 100 shows at flip $on ($((3 - n)) frame(s) after the frame that reads it)"
	expect "$CHECK $(fl $T $((off - 1))) 960 540 green >/dev/null && $CHECK $(fl $T $off) 960 540 red >/dev/null" "  and let go at flip 140, at flip $off"
	nosan "$T"
done
# 68b: the frames game (a colour per frame; the pad read into RAM, the PSG silent while B is held): what run-ahead 2 shows
# at flip 120 is what flip 122 shows without it; the sound the core made and the state saved at flip 200 are the same
T0=$(newroot t68b0)
T2=$(newroot t68b2)
echo "runahead=2" >>"$T2/root/genplus-ps5.ini"
for T in $T0 $T2; do
	$ROM "$T/root/roms/frames.md" frames >/dev/null
	rc=$(GENPLUS_HOST_CORE_AUDIO=$T/core.raw run "$T" "0:0;150:$CROSS;170:0;180:$CROSS;181:0;200:$L2UP;202:0;$(QUITAT 260)" "120,121,122" "$T/root/roms/frames.md")
	expect "[ $rc = 0 ] && grep -q 'save state 1: ok' $T/root/logs/boot.log" "$(basename $T): Cross held twice, state 1 saved at flip 200"
done
P0=$(pix $(fl $T0 122) 960 540); P2=$(pix $(fl $T2 120) 960 540); P0b=$(pix $(fl $T0 120) 960 540)
expect "[ \"$P2\" = \"$P0\" ] && [ \"$P2\" != \"$P0b\" ]" "run-ahead 2: flip 120 shows the frame flip 122 shows without it ($P2; flip 120 without it: $P0b)"
expect "cmp -s $T0/core.raw $T2/core.raw" "the sound the core made is the same, byte for byte ($(stat -c %s $T0/core.raw 2>/dev/null) bytes): the real frames' sound, the core's sound buffers and filters put back after each load"
L=$(python3 tests/tone_levels.py $T2/core.raw 44100 1.0 440.1 998.7 700)
echo "    the tones from 1 to 1.5 s: $L"
expect "tones '$L'" "  the YM2612 (440 Hz) and the PSG (998.7 Hz) both playing"
expect "cmp -s $T0/root/states/MegaDrive/frames.state1 $T2/root/states/MegaDrive/frames.state1" "the state saved at flip 200 is the same, byte for byte (the game's memory with the pad's bytes, the sound chips)"
expect "pure $(fl $T0 120) && pure $(fl $T0 121) && pure $(fl $T0 122) && [ \"$(pix $(fl $T0 121) 960 540)\" != \"$P0b\" ]" "a Mega Drive game's frames are their own colours, the Game Gear LCD ghosting on (up to 2.5.1 it blended each with the frames before)"
nosan "$T2"
# 68c: a 32X game (PicoDrive): with run-ahead 1, Cross shows at once (the 68000 passes it on to the SH-2 a frame later); its
# sound with the YM2612 and the PSG the same byte for byte; with the 32X's PWM too (fed by the 68000 at its own pace) the
# frames' edges no rougher than the rest (no click that stands out of the PWM's own full-swing steps), though not sample
# for sample: PicoDrive's state load wakes its processors from their idle detection, which shifts their timing a little
# (as RetroArch's run-ahead does)
T0=$(newroot t68c0)
T1=$(newroot t68c1)
TP=$(newroot t68cp)
echo "runahead=1" >>"$T1/root/genplus-ps5.ini"
echo "runahead=1" >>"$TP/root/genplus-ps5.ini"
for T in $T0 $T1 $TP; do
	kind=fm
	[ $T = $TP ] && kind=fmpwm
	$ROM "$T/root/roms/fm.32x" $kind >/dev/null
	rc=$(GENPLUS_HOST_CORE_AUDIO=$T/core.raw run "$T" "0:0;100:$CROSS;160:0;$(QUITAT 220)" "99,100,101" "$T/root/roms/fm.32x")
	expect "[ $rc = 0 ] && grep -q 'running \"fm\" (32X).*; core PicoDrive' $T/root/logs/boot.log" "$(basename $T): the 32X game ($kind) ran on PicoDrive"
done
expect "$CHECK $(fl $T0 100) 960 810 red >/dev/null && $CHECK $(fl $T0 101) 960 810 green >/dev/null && $CHECK $(fl $T1 99) 960 810 red >/dev/null && $CHECK $(fl $T1 100) 960 810 green >/dev/null" "run-ahead 1: Cross pressed at flip 100 shows at flip 100, a frame sooner than without (flip 101)"
expect "cmp -s $T0/core.raw $T1/core.raw" "PicoDrive's sound the same, byte for byte ($(stat -c %s $T0/core.raw 2>/dev/null) bytes): its mixer filters put back after each load"
L=$(python3 tests/tone_levels.py $T1/core.raw 44100 1.0 440.1 998.7 700)
echo "    the tones from 1 to 1.5 s: $L"
expect "tones '$L'" "  the YM2612 (440 Hz) and the PSG (998.7 Hz) both playing"
EP=$(python3 tests/tone_levels.py $TP/core.raw 44100 1.0 --edges 735); E1=$(python3 tests/tone_levels.py $T1/core.raw 44100 1.0 --edges 735)
echo "    the steps between samples at the frames' edges and elsewhere: with the PWM $EP, without $E1"
expect "python3 -c \"import sys; p = dict(kv.split('=') for kv in sys.argv[1].split()); q = dict(kv.split('=') for kv in sys.argv[2].split()); sys.exit(not (int(p['other']) > 4 * int(q['other']) and int(p['edge']) < 1.1 * int(p['other'])))\" '$EP' '$E1'" "  with the 32X's PWM playing as well: the frames' edges no rougher than the rest (no click that stands out)"
expect "$CHECK $(fl $TP 99) 960 810 red >/dev/null && $CHECK $(fl $TP 100) 960 810 green >/dev/null" "  and Cross still at flip 100"
nosan "$T1"
nosan "$TP"
# 68d: rewind (L2 + R2) with run-ahead 2 on: the game goes back, then runs on, Cross still 2 frames sooner
T=$(newroot t68d)
echo "runahead=2" >>"$T/root/genplus-ps5.ini"
$ROM "$T/root/roms/lag.md" lag3 >/dev/null
rc=$(GENPLUS_HOST_REALTIME=1 run "$T" "0:0;100:$L2R2;140:0;200:$CROSS;240:0;$(QUITAT 300)" "200,201" "$T/root/roms/lag.md")
expect "[ $rc = 0 ] && grep -q 'rewind on' $T/root/logs/boot.log && grep -q 'rewind off' $T/root/logs/boot.log && $CHECK $(fl $T 200) 960 540 red >/dev/null && $CHECK $(fl $T 201) 960 540 green >/dev/null" "after a rewind the game runs on with run-ahead 2: Cross pressed at flip 200 shows at flip 201"
nosan "$T"
# 68e: frames ahead that don't fit in a frame's time (here: a budget of 0.001 ms) for two 2-second windows in a row are
# lowered for the game to what fits (here none), said on the screen and in the log; the setting stays as it was
T=$(newroot t68e)
echo "runahead=2" >>"$T/root/genplus-ps5.ini"
$ROM "$T/root/roms/lag.md" lag3 >/dev/null
rc=$(GENPLUS_HOST_RUNAHEAD_BUDGET_MS=0.001 run "$T" "0:0;400:$CROSS;440:0;$(QUITAT 500)" "402,403" "$T/root/roms/lag.md")
expect "[ $rc = 0 ] && [ \$(grep -c 'run-ahead: 2 frame(s) kept this game.s work at .* ms a frame (over 0.0 ms; a frame ahead .* ms): 0 for this game' $T/root/logs/boot.log) = 1 ] && grep -q 'run-ahead: 0 frame(s) (lowered for this game: too heavy)' $T/root/logs/boot.log" "2 frames ahead too heavy for 4 s: none for this game (the log says so, once)"
expect "grep -q 'Run-ahead off: this game is too heavy for it' $T/root/logs/boot.log && ! grep -q 'Run-ahead lowered to' $T/root/logs/boot.log" "  said on the screen"
expect "$CHECK $(fl $T 402) 960 540 red >/dev/null && $CHECK $(fl $T 403) 960 540 green >/dev/null && grep -q '^runahead=2' $T/root/genplus-ps5.ini" "  the game answers 3 frames late again (Cross at flip 400, green at 403); the setting is still 2"
nosan "$T"
# 68f: the Game Gear LCD ghosting (on by default) on a Game Gear game: let go of Cross (green), the next frames fade from
# green to red; with it off, red at once
T=$(newroot t68f)
$ROM "$T/root/roms/lcd.gg" >/dev/null
rc=$(run "$T" "0:0;60:$CROSS;100:0;$(QUITAT 200)" "103" "$T/root/roms/lcd.gg")
G1=$(pix $(fl $T 103) 960 540)
echo "gg_lcd=0" >>"$T/root/genplus-ps5.ini"
rc2=$(run "$T" "0:0;60:$CROSS;100:0;$(QUITAT 200)" "103" "$T/root/roms/lcd.gg")
G0=$(pix $(fl $T 103) 960 540)
echo "    3 frames after Cross is let go: $G1 with the ghosting, $G0 without"
expect "[ $rc = 0 ] && [ $rc2 = 0 ] && [ \$(echo $G1 | cut -d' ' -f2) -gt 40 ] && [ \$(echo $G0 | cut -d' ' -f2) -lt 20 ]" "a Game Gear game: the green fades with the ghosting on, gone at once with it off"
nosan "$T"
# 68g: a game's own settings keep its own run-ahead (games/MegaDrive/lag.ini: 2); the global settings keep theirs (Off)
T=$(newroot t68g)
$ROM "$T/root/roms/lag.md" lag3 >/dev/null
mkdir -p "$T/root/games/MegaDrive"
printf 'runahead=2\n' >"$T/root/games/MegaDrive/lag.ini"
rc=$(run "$T" "0:0;100:$CROSS;140:0;$(QUITAT 200)" "100,101" "$T/root/roms/lag.md")
expect "[ $rc = 0 ] && grep -q 'this game.s own settings' $T/root/logs/boot.log && grep -q '\[emu\] run-ahead: 2 frame(s)\$' $T/root/logs/boot.log && $CHECK $(fl $T 100) 960 540 red >/dev/null && $CHECK $(fl $T 101) 960 540 green >/dev/null" "a game's own settings: its run-ahead 2 (Cross at flip 100, green at 101)"
expect "grep -q '^runahead=0' $T/root/genplus-ps5.ini && grep -q '^runahead=2' $T/root/games/MegaDrive/lag.ini" "  the global settings keep Off, the game's file its 2"
nosan "$T"
# 68h: an MD+ game's CD music (the test disc's track 2, looped, read from its .bin): the same byte for byte with run-ahead 2
T0=$(newroot t68h0)
T2=$(newroot t68h2)
echo "runahead=2" >>"$T2/root/genplus-ps5.ini"
for T in $T0 $T2; do
	$ROM "$T/root/roms/mdp.md" mdplus >/dev/null
	$CD "$T/root/roms/mdp.cue" --loop >/dev/null
	rc=$(GENPLUS_HOST_CORE_AUDIO=$T/core.raw run "$T" "0:0;$(QUITAT 300)" "" "$T/root/roms/mdp.md")
	expect "[ $rc = 0 ]" "$(basename $T): the MD+ game ran"
done
L=$(python3 tests/tone_levels.py $T2/core.raw 44100 2.0 1000 1500 700)
echo "    the CD tones from 2 to 2.5 s: $L"
expect "cmp -s $T0/core.raw $T2/core.raw && python3 -c \"import sys; d = dict(kv.split('=') for kv in sys.argv[1:]); sys.exit(not (int(d['1000']) > 1000 and int(d['700']) < 100))\" $L" "an MD+ game's CD music: the same byte for byte with run-ahead 2 (the CD drive's place in the track put back each frame)"
nosan "$T2"
unset GENPLUS_HOST_RUNAHEAD_BUDGET_MS
fi

echo
echo "passed $PASS, failed $FAIL  (work dir $WORK)"
[ $FAIL = 0 ]
