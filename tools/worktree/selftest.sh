#!/usr/bin/env bash
# Regression suite for the shell-command inspector behind the Bash guard.
# Every case is a real shape seen in this workspace; the guard is only as good
# as its false-positive rate, so read-only and out-of-scope commands are tested
# as heavily as the writes it must catch.
#
# Usage: bash selftest.sh   (exit 0 = all green)

cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
W="${KEEL_WT_WORKSPACE:-$HOME/www}"
# Projects live in group folders (~/www/Clients/SignalBots/...), so every
# project path below is resolved by name the way wt resolves it.
export KEEL_WT_WORKSPACE="$W"
. ./lib.sh
r() { keel_wt_resolve_repo "$1" || printf '%s/%s' "$W" "$1"; }
MART="$(r martiland)"; REV="$(r revenika)"; KCMS="$(r keel-cms)"; SB="$(r signalbots)"
MSITE="$(r miladsafaei-site)"; MSITE_PARENT="$(dirname "$MSITE")"
pass=0; fail=0

check() {
  local want="$1" desc="$2" cmd="$3" got
  got="$(python3 cmd-inspect.py "$cmd" | sed -n 1p)"
  got="${got:-CLEAN}"
  if [ "$got" = "$want" ]; then
    pass=$((pass+1))
  else
    fail=$((fail+1))
    printf "FAIL  %-52s want=%-6s got=%s\n" "$desc" "$want" "$got"
  fi
}

check WRITE "heredoc write into a shared tree"      "cat > $MART/x.py <<EOF
hi
EOF"
check WRITE "redirect into a shared tree"           "echo hi > $REV/README.md"
check WRITE "append into a shared tree"             "echo hi >> $REV/README.md"
check WRITE "tee into a shared tree"                "echo x | tee $KCMS/README.md"
check WRITE "sed -i on a shared file"               "sed -i s/a/b/ $MART/README.md"
check WRITE "cp destination in a shared tree"       "cp /tmp/a.txt $MART/README.md"
check WRITE "rm inside a shared tree"               "rm -f $REV/README.md"
check WRITE "write reached through a second stmt"   "cd /tmp && echo x > $MART/a.txt"
check WRITE "new file in a shared tree"             "echo x > $MART/brand-new.txt"

check WRITE "quoted decoy does not hide a real write" "echo \"a > b\" > $REV/README.md"

# A repo nested one level inside a plain folder is a project too.
if [ -e "$MSITE/.git" ]; then
  check WRITE "write into a nested project"           "echo x > $MSITE/README.md"
  check CLEAN "write into the plain parent folder"    "echo x > $MSITE_PARENT/notes.txt"
fi

check CLEAN "read-only cat of a shared tree"        "cat $REV/README.md"
check CLEAN "ASCII arrow inside a quoted echo"      "echo \"   -> wt exit 0\""
check CLEAN "ASCII arrow in single quotes"          "echo 'deploy -> done'"
check CLEAN "stderr redirected onto stdout"         "wt deploy revenika 2>&1 | tail -6"
check CLEAN "grep whose pattern looks like a path"  "grep -n s/a/b/ $MART/README.md"
check CLEAN "git command against a shared tree"     "git -C $REV status"
check CLEAN "git worktree remove"                   "git -C $REV worktree remove --force $W/.worktrees/revenika/aaaa1111"
check CLEAN "loop reading every project"            "for p in $W/*/; do git -C \"\$p\" status; done"
check CLEAN "podman bind-mounting a shared tree"    "podman run -v $SB:/app:z img"
check CLEAN "write into this session worktree"      "echo x > $W/.worktrees/ai-chat-switch/aaaa1111/x.txt"
check CLEAN "write into a legacy worktree root"     "echo x > $W/.sb-worktrees/tgbot/x.txt"
check CLEAN "write outside any project"             "echo x > $W/TODO.md"
check CLEAN "write into a git-ignored data dir"     "echo x > $SB/backend/media/x.png"
check CLEAN "rm outside, assignment on next line"   "rm -f /tmp/x
b=\$(git -C $REV rev-parse HEAD)
echo \$b"
check CLEAN "heredoc body quoting a blocked write"  "cat > /tmp/doc <<EOF
echo x > $REV/x
EOF"

check WRITE "curl -o into a shared tree"            "curl -s https://x/y -o $MART/y.json"
check WRITE "wget -O into a shared tree"            "wget https://x/y -O $REV/y.html"
check CLEAN "journalctl output FORMAT, not a file"  "journalctl --user -u sb-watch-main.service -o cat"
check CLEAN "podman output format"                  "podman ps -o json"
check CLEAN "kubectl output format"                 "kubectl get pods -o yaml"
check CLEAN "ps column format"                      "ps -o pid,cmd"
check CLEAN "format flag next to a shared path"     "git -C $REV log -o oneline"

check CLEAN "pip install is not coreutils install"   "cd $REV && pip install -q \".[server]\" 2>&1 | tail -2"
check CLEAN "podman rm removes a container"         "cd $REV && podman rm -f revenika-web"
check WRITE "git rm still writes the tree"          "git rm -rq $REV/README.md"
check WRITE "install as the command still writes"   "install -m 644 /tmp/a $REV/README.md"

check CLEAN "relative write after cd out of a repo"  "cd $W/.worktrees && echo x > note.txt"
check WRITE "relative write after cd into a repo"   "cd $REV && echo x > README.md"
check CLEAN "cd through a variable set earlier"     "R=$W/.worktrees; cd \$R && echo x > note.txt"
check WRITE "variable cd into a repo still caught"  "R=$REV; cd \$R && echo x > README.md"
check WRITE "unknown variable cd stays strict"      "cd \$NOPE && echo x > $REV/README.md"
check CLEAN "git -C outside a repo, relative rm"    "git -C $W/.worktrees rm -rq note.txt"
check WRITE "git -C into a repo, relative rm"       "git -C $REV rm -q README.md"
check CLEAN "quoted semicolon does not split"       "echo \"a; cd $REV\" > /tmp/x"

check DEPLOY "image workflow dispatch"              "cd $REV && gh workflow run build-image.yml"
check DEPLOY "dispatch by workflow name"            "gh workflow run \"Build & push web image\""
check CLEAN  "non-deploy workflow dispatch"         "gh workflow run version-guard.yml"
check CLEAN  "heredoc body quoting a dispatch"      "cat > /tmp/doc <<EOF
gh workflow run build-image.yml
EOF"

printf "\n%d passed, %d failed\n" "$pass" "$fail"
[ "$fail" = "0" ]
