#!/bin/bash
# Measures the terminal it runs in: how fast it takes in text, and what a chat that is working costs it.
# Results are appended to /private/tmp/shellstar-bench-results.txt, one line per test.
#
#   In the app:        SHELLSTAR_DEMO_CHAT="$PWD/Tests/bench.sh" ./Tests/demo.sh   and then New Chat
#   In Terminal.app:   ./Tests/bench.sh   in a window of the same size
#
# BENCH_REPEAT says how many times each file is written (default 5). The files are made once, in
# /private/tmp/shellstar-bench-data (about 120 MB). docs/how-it-works.md has the numbers of one such run.
data=/private/tmp/shellstar-bench-data
out=/private/tmp/shellstar-bench-results.txt
case "${TERM_PROGRAM:-}" in
  Shellstar) label=built-in; pid=$(pgrep -a -x Launcher | head -1) ;;
  Apple_Terminal) label=terminal-app; pid=$(pgrep -a -x Terminal | head -1) ;;
  *) label=${TERM_PROGRAM:-unknown}; pid=$PPID ;;
esac
round=${BENCH_ROUND:-1}
repeat=${BENCH_REPEAT:-5}

now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
cpu() { ps -o time= -p "$pid" | perl -ne 'if (/(\d+):(\d+)\.(\d+)/) { printf "%.2f", $1*60+$2+$3/100 }'; }
rss() { ps -o rss= -p "$pid" | tr -d ' '; }
# The terminal answers a cursor report only after it has taken in everything written before it.
synced() { printf '\033[6n'; IFS= read -rs -d R -t 300 _ < /dev/tty; }
minus() { perl -e 'printf "%.2f", $ARGV[0]-$ARGV[1]' "$1" "$2"; }

if [ ! -f "$data/ready" ]; then
  mkdir -p "$data"
  perl -e '
    my $d = shift;
    open(my $f, ">", "$d/ascii.txt");
    for my $i (1..400000) { printf $f "%06d The quick brown fox jumps over the lazy dog; 0123456789 abcdefghijklmnopqrstuvwxyz ABCDEFGHIJKLMN\n", $i }
    close $f;
    open($f, ">", "$d/color.txt");
    my @w = qw(func let var return guard import struct class private static await async throws String Int);
    for my $i (1..150000) {
      my $l = sprintf("\e[38;5;244m%6d\e[0m ", $i);
      for my $j (0..9) {
        my $k = ($i * 7 + $j * 13) % 15;
        if ($j % 3 == 0) { $l .= sprintf("\e[1;38;2;%d;%d;%dm%s\e[0m ", 80 + $k * 10, 200 - $k * 8, 120 + $k * 5, $w[$k]) }
        elsif ($j % 3 == 1) { $l .= sprintf("\e[38;5;%dm%s\e[39m ", 100 + $k * 3, $w[$k]) }
        else { $l .= sprintf("\e[4m%s\e[24m\e[48;5;236m \e[49m", $w[$k]) }
      }
      print $f $l, "\n";
    }
    close $f;
    open($f, ">:raw", "$d/unicode.txt");
    for my $i (1..150000) { printf $f "%06d Čas je zlato — šuštar žveči; 日本語のテキスト 한국어 текст ✔ → ░▒▓ 😀🚀 naïve café Ærø\n", $i }
    close $f;
    # A full screen drawn again and again, as a program on the alternate screen does.
    open($f, ">:raw", "$d/fullscreen.txt");
    for my $n (1..3000) {
      print $f "\e[?2026h\e[H";
      for my $r (1..30) {
        printf $f "\e[2K\e[38;5;%dm%03d\e[0m │ frame %05d row %02d \e[1m%s\e[0m %s\r\n", 30 + ($n + $r) % 200, $r, $n, $r, "status", "x" x (40 + ($n + $r) % 40);
      }
      print $f "\e[?2026l";
    }
    close $f;
    # What Claude Code does: it rewrites the lines at the bottom, and now and then a line scrolls away above them.
    open($f, ">:raw", "$d/inline.txt");
    print $f "\n" x 12;
    for my $n (1..6000) {
      print $f "\e[?2026h\e[12A";
      if ($n % 5 == 0) { printf $f "\e[2K\e[38;5;245m● Read(Sources/File%04d.swift)\e[0m\r\n", $n }
      for my $r (1..12) {
        printf $f "\e[2K\e[38;5;%dm%s\e[0m streaming answer line %02d of step %05d %s\r\n", 170 + $r, ($r == 1 ? "✻" : " "), $r, $n, "." x ($n % 30);
      }
      print $f "\e[?2026l";
    }
    close $f;
    open($f, ">", "$d/ready"); close $f;
  ' "$data"
fi

old=$(stty -g)
stty -icanon -echo min 1 time 0
printf '\033[2J\033[H'
synced
echo "$label round=$round size cols=$(tput cols) rows=$(tput lines) rss_mb=$(( $(rss) / 1024 ))" >> "$out"

run() {  # NAME FILE
  local t0 t1 c0 c1 i files=()
  # Several times over, so that the time is long enough to measure.
  for ((i=0; i<repeat; i++)); do files+=("$2"); done
  printf '\033[2J\033[H'
  synced
  sleep 1
  c0=$(cpu); t0=$(now)
  cat "${files[@]}"
  synced
  t1=$(now)
  # Drawing may go on after the last byte was taken in. Its processor time counts as well.
  sleep 2
  c1=$(cpu)
  local bytes=$(( $(stat -f %z "$2") * repeat )) wall=$(minus "$t1" "$t0")
  echo "$label round=$round $1 mb=$(perl -e 'printf "%.1f", $ARGV[0]/1048576' "$bytes") wall=$wall mb_per_s=$(perl -e 'printf "%.1f", $ARGV[0]/1048576/$ARGV[1]' "$bytes" "$wall") cpu=$(minus "$c1" "$c0") rss_mb=$(( $(rss) / 1024 ))" >> "$out"
}
run ascii "$data/ascii.txt"
run color "$data/color.txt"
run unicode "$data/unicode.txt"
run fullscreen "$data/fullscreen.txt"
run inline "$data/inline.txt"

# A chat that is working at the pace of a real one: a status line and twelve lines of text drawn
# again 12 times a second for 20 seconds. What counts is the processor time the terminal needs for it.
printf '\033[2J\033[H'
synced
sleep 1
c0=$(cpu)
perl -e '
  use Time::HiRes qw(sleep time);
  $| = 1;
  my @spin = ("✻", "✽", "✶", "✳", "✢", "·");
  print "\n" x 13;
  my $end = time + 20; my $n = 0;
  while (time < $end) {
    $n++;
    print "\e[?2026h\e[13A";
    printf "\e[2K\e[38;5;208m%s\e[0m Thinking… (%ds · ↓ %.1fk tokens · esc to interrupt)\r\n", $spin[$n % 6], $n / 12, $n * 0.012;
    for my $r (1..12) { printf "\e[2K  \e[38;5;250mThe answer so far, line %02d: %s\e[0m\r\n", $r, "word " x (($n / 6 + $r) % 10) }
    print "\e[?2026l";
    sleep 0.08;
  }
'
synced
sleep 1
c1=$(cpu)
echo "$label round=$round spinner seconds=20 cpu=$(minus "$c1" "$c0") rss_mb=$(( $(rss) / 1024 ))" >> "$out"

stty "$old"
printf '\033[2J\033[H'
echo "done $label round=$round" >> "$out"
echo "Measured. Results are in $out"
# Stays open, so that the chat does not end and the window keeps its state.
if [ "$label" = built-in ]; then while :; do sleep 3600; done; fi
