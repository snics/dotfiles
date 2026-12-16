#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["playwright"]
# ///
"""Render every prompt state into _docs/prompt/img/*.png and write _docs/prompt/README.md.

Each state runs the real starship binary with zsh/.config/starship.toml and the real
zsh hooks (56-k8s-prompt.zsh, 57-prompt-variants.zsh) in a throwaway HOME full of
fixture repositories, a fake kubeconfig and a Worktrunk worktree. Only the battery
cannot be faked; those two states swap the battery module for its look.

    uv run _docs/prompt/render.py

Needs: starship, zsh, git, wt, kubectl, Google Chrome (Playwright drives it) and
Lilex Nerd Font installed. Icons are written as escapes on purpose: some editing
tools drop characters in U+E000-U+F8FF (zsh/AGENTS.md).
"""
import html
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DOCS = Path(__file__).resolve().parent
REPO = DOCS.parent.parent
CONFIG = REPO / "zsh/.config/starship.toml"
HOOKS = [REPO / "zsh/conf.d/56-k8s-prompt.zsh", REPO / "zsh/conf.d/57-prompt-variants.zsh"]
IMG = DOCS / "img"
REAL_HOME = Path.home()

WORK = Path(tempfile.mkdtemp(prefix="prompt-render-"))
HOME = WORK / "home"
HOME.mkdir()

GIT_ENV = dict(GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1",
               GIT_AUTHOR_NAME="Demo", GIT_AUTHOR_EMAIL="demo@example.com",
               GIT_COMMITTER_NAME="Demo", GIT_COMMITTER_EMAIL="demo@example.com")


def sh(cmd, cwd=None):
    env = dict(os.environ, HOME=str(HOME), **GIT_ENV)
    subprocess.run(cmd, shell=True, cwd=cwd, env=env, check=True, capture_output=True)


def repo(rel, branch="main", files=("README.md",), remote=False):
    p = HOME / rel
    p.mkdir(parents=True, exist_ok=True)
    sh(f"git init -q -b {branch} && git config commit.gpgsign false", p)
    for f in files:
        (p / f).parent.mkdir(parents=True, exist_ok=True)
        (p / f).write_text("demo\n")
    sh("git add -A && git commit -q -m init", p)
    if remote:
        bare = WORK / "remotes" / (rel.replace("/", "_") + ".git")
        bare.parent.mkdir(parents=True, exist_ok=True)
        sh(f"git clone -q --bare . '{bare}' && git remote add origin '{bare}' && git fetch -q origin "
           f"&& git branch -q -u origin/{branch}", p)
    return p


def commit(p, name):
    (p / name).write_text(f"{name}\n")
    sh(f"git add -A && git commit -q -m '{name}'", p)


def push_from_clone(p, n, tmpname):
    sh(f"git clone -q \"$(git remote get-url origin)\" ../{tmpname} && cd ../{tmpname} "
       f"&& git config commit.gpgsign false && for i in $(seq {n}); do echo $i > r$i; git add -A; "
       f"git commit -q -m r$i; done && git push -q origin main && cd .. && rm -rf {tmpname}", p)
    sh("git fetch -q origin", p)


# ── Fixtures ────────────────────────────────────────────────────────────
(HOME / "Projects/Clients").mkdir(parents=True)
clean = repo("Projects/Startups/DevNinjas/dn-platform", remote=True, files=("README.md", "apps/web/index.ts"))
dirty = repo("Projects/Startups/DevNinjas/dn-api", remote=True, files=("a.go", "b.go", "c.go", "go.mod"))
(dirty / "a.go").write_text("changed\n"); (dirty / "b.go").write_text("changed\n")
(dirty / "new.go").write_text("new\n"); (dirty / "c.go").write_text("staged\n"); sh("git add c.go", dirty)
ahead = repo("Projects/GitHub/ahead-demo", remote=True); commit(ahead, "x1"); commit(ahead, "x2")
behind = repo("Projects/GitHub/behind-demo", remote=True); push_from_clone(behind, 3, "_behind")
div = repo("Projects/GitHub/diverged-demo", remote=True); push_from_clone(div, 2, "_div"); commit(div, "local1")
stash = repo("Projects/GitHub/stash-demo", remote=True)
(stash / "README.md").write_text("wip\n"); sh("git stash -q", stash)
merge = repo("Projects/GitHub/merge-demo", files=("app.go", "go.mod"))
sh("git checkout -q -b feature && echo feature > app.go && git commit -qam f && git checkout -q main "
   "&& echo main > app.go && git commit -qam m && (git merge -q feature || true)", merge)
rebase = repo("Projects/GitHub/rebase-demo", files=("app.go", "go.mod"))
sh("git checkout -q -b feature && for i in 1 2 3 4 5; do echo f$i > f$i.go; git add -A; git commit -qm f$i; done "
   "&& echo x > app.go && git commit -qam fx && git checkout -q main && echo y > app.go && git commit -qam my "
   "&& git checkout -q feature && (git rebase -q main >/dev/null 2>&1 || true)", rebase)
detached = repo("Projects/GitHub/detached-demo")
sh("git tag v1.4.0 && git checkout -q \"$(git rev-parse HEAD)\"", detached)

# Linked worktrees, made the way they are made for real: Worktrunk.
wt_cfg = WORK / "worktrunk.toml"
wt_cfg.write_text('worktree-path = "~/Projects/_worktrees/{{ repo }}/{{ branch | sanitize }}"\n')
for br in ("feat/login", "feat/keycloak-oidc-login-refresh-token-rotation"):
    sh(f"wt --config '{wt_cfg}' -C '{clean}' switch --create '{br}' --no-hooks --no-cd")
wt_login = HOME / "Projects/_worktrees/dn-platform/feat-login"
wt_long = HOME / "Projects/_worktrees/dn-platform/feat-keycloak-oidc-login-refresh-token-rotation"

ro = HOME / "Projects/Clients/readonly-share"; ro.mkdir(parents=True)
talks = HOME / "Projects/Talks/Einführung in Rancher/12. GitOps mit Fleet"; talks.mkdir(parents=True)
talks_repo = repo("Projects/Talks/Einführung in Rancher/12. GitOps mit Fleet/fleet-workshop")

go = repo("Projects/GitHub/badge-service", files=("go.mod", "main.go"))
(go / "go.mod").write_text("module example.com/badge\n\ngo 1.24\n")
rs = repo("Projects/GitHub/dn-dns", files=("Cargo.toml", "src/main.rs"))
(rs / "Cargo.toml").write_text('[package]\nname = "dn-dns"\nversion = "0.1.0"\nedition = "2021"\n')
node = repo("Projects/GitHub/DevNinjas.io-next", files=("package.json", "package-lock.json"))
(node / "package.json").write_text('{"name":"web"}\n')
bun = repo("Projects/GitHub/content-factory", files=("package.json", "bun.lock"))
(bun / "package.json").write_text('{"name":"cf"}\n')
for p in (go, rs, node, bun):
    sh("git commit -qam lang", p)
dock = repo("Projects/GitHub/bull-board-docker", files=("compose.yaml", "Dockerfile"))
k8s = repo("Projects/Startups/DevNinjas/dn-k8s-infrastructure", remote=True, files=("kustomization.yaml",))
if (REAL_HOME / ".tool-versions").exists():  # asdf shims (node, bun) need it
    shutil.copy(REAL_HOME / ".tool-versions", HOME / ".tool-versions")

KUBE = WORK / "kubeconfig"


def kubeconfig(ctx, ns=None):
    nsline = f", namespace: {ns}" if ns else ""
    KUBE.write_text(f"apiVersion: v1\nkind: Config\ncurrent-context: {ctx}\ncontexts:\n- name: {ctx}\n"
                    f"  context: {{cluster: c, user: u{nsline}}}\nclusters:\n- name: c\n"
                    f"  cluster: {{server: https://127.0.0.1:6443}}\nusers:\n- name: u\n  user: {{}}\n")


def variant(name, edit):
    p = WORK / f"{name}.toml"
    p.write_text(edit(CONFIG.read_text(encoding="utf-8")), encoding="utf-8")
    return p


MEM_CFG = variant("mem", lambda s: s.replace("threshold = 95", "threshold = -1"))


def battery_cfg(pct, style):  # the battery cannot be faked: same look, fixed value
    seg = f"[│ ](surface2)[\U000f0083 {pct}%]({style}) "
    return variant(f"bat{pct}", lambda s: s.replace("$battery", seg))


# ── Render through the real zsh hooks ───────────────────────────────────
STRIP = ("SSH_CONNECTION", "SSH_CLIENT", "SSH_TTY", "STARSHIP_KUBE", "STARSHIP_SSH", "DOCKER_CONTEXT",
         "STARSHIP_CONFIG", "STARSHIP_SHELL", "STARSHIP_SESSION_KEY", "KUBECONFIG", "DIRENV_DIR", "DIRENV_FILE")
BASE_ENV = {k: v for k, v in os.environ.items() if k not in STRIP}
BASE_ENV.update(HOME=str(HOME), USER="nico", LOGNAME="nico", COLUMNS="140", TERM="xterm-256color",
                XDG_CACHE_HOME=str(WORK / "cache"), XDG_CONFIG_HOME=str(HOME / ".config"),
                KUBECONFIG=str(KUBE), ASDF_DATA_DIR=str(REAL_HOME / ".asdf"), GOTOOLCHAIN="local",
                RUSTUP_HOME=os.environ.get("RUSTUP_HOME", str(REAL_HOME / ".rustup")),
                CARGO_HOME=os.environ.get("CARGO_HOME", str(REAL_HOME / ".cargo")), **GIT_ENV)
kubeconfig("docker-desktop")


def render(cwd, config=CONFIG, env=None, args=(), present=False):
    e = dict(BASE_ENV, STARSHIP_CONFIG=str(config)); e.update(env or {})
    hooks = "; ".join(f"source '{h}'" for h in HOOKS)
    script = (f"{hooks}; cd -- \"$TARGET\"; {'present on >/dev/null; ' if present else ''}"
              "for f in $precmd_functions; do $f; done; exec starship prompt \"$@\"")
    out = subprocess.run(["zsh", "-f", "-c", script, "zsh", *args], env=dict(e, TARGET=str(cwd)),
                         capture_output=True, text=True, check=True).stdout
    return out.lstrip("\n").rstrip("\n")


def continuation():
    e = dict(BASE_ENV, STARSHIP_CONFIG=str(CONFIG), PWD=str(clean))
    return subprocess.run(["starship", "prompt", "--continuation"], cwd=clean, env=e,
                          capture_output=True, text=True).stdout.strip("\n")


K = {"STARSHIP_KUBE": "1"}
S = []  # (group, id, title, explanation, ansi)


def add(group, sid, title, text, ansi):
    S.append((group, sid, title, text, ansi))


LOC, GIT, LANG, K8S, SYS, RES = "Location", "Git", "Languages", "Docker and Kubernetes", "System", "Result line"

add(LOC, "O1", "Home", "The Apple logo always leads. Outside a repository the whole path is blue.", render(HOME))
add(LOC, "O2", "Folder outside a repository", "A plain folder: the path in blue, no Git part.", render(HOME / "Projects/Clients"))
add(LOC, "O3", "Repository, clean",
    "The path up to the repository is dimmed, the repository name bold lavender, the branch mauve. "
    "Nothing after the branch: no changes, in sync with the remote.", render(clean))
add(LOC, "O4", "Subfolder of a repository",
    "The part after the repository name is blue again. Node.js shows because this folder holds TypeScript.",
    render(clean / "apps/web"))
add(LOC, "O5", "Worktree",
    "A tree icon instead of the branch icon: a linked worktree, not the main checkout. "
    "~/Projects/_worktrees reads ~/wt, so the path is wt/<repo>/<worktree>.", render(wt_login))
add(LOC, "O6", "Training folder",
    "In ~/Projects/Talks and ~/Projects/Workshop only the last two folders show, behind a school icon. "
    "`present` turns this on in every folder of the shell, `present off` ends it.", render(talks_repo))
add(LOC, "O7", "Training folder outside a repository", "Just as short, without the Git part.", render(talks))
ro.chmod(0o555)
add(LOC, "O8", "Read-only folder", "A red lock after the path: you cannot write here.", render(ro))
ro.chmod(0o755)
add(LOC, "O9", "Over SSH",
    "A rounded peach pill with a server icon names user and host: you are on another machine. "
    "It is the only filled element in the prompt; locally it is absent.",
    render(HOME, env={"SSH_CONNECTION": "10.0.0.2 5022 10.0.0.9 22"}))

add(GIT, "G1", "Changed, staged, new",
    "Pencil (yellow): changed files. Check mark (green): staged files, ready to commit. "
    "File with plus (yellow): new, untracked files. Each with its count.", render(dirty))
add(GIT, "G2", "Ahead", "⇡ green: local commits that are not pushed yet.", render(ahead))
add(GIT, "G3", "Behind", "⇣ red: commits on the remote that you do not have yet.", render(behind))
add(GIT, "G4", "Diverged", "⇡⇣ maroon: both sides have new commits; a rebase or merge is due.", render(div))
add(GIT, "G5", "Stash",
    "An archive box with the number of stash entries. Grey, because the stash is shared by all worktrees.", render(stash))
add(GIT, "G6", "Merge with a conflict", "MERGING in peach, =1 red: one file has a conflict.", render(merge))
add(GIT, "G7", "Rebase in progress",
    "No branch while a rebase stops: the commit hash, REBASING with step x/y, and the conflicts.", render(rebase))
add(GIT, "G8", "Detached HEAD", "No branch checked out: commit hash and, if there is one, its tag, in peach.", render(detached))
add(GIT, "G9", "Long branch name", "Branch names are cut after 28 characters with …. Here in a worktree, hence the tree icon.", render(wt_long))

add(LANG, "S1", "Go", "Icon and version, only in Go projects (go.mod).", render(go))
add(LANG, "S2", "Rust", "Only in Rust projects (Cargo.toml). The version comes from rustup and costs some time.", render(rs))
add(LANG, "S3", "Node.js", "Only in Node.js projects without bun.lock.", render(node))
add(LANG, "S4", "Bun", "Only in Bun projects (bun.lock).", render(bun))

add(K8S, "K1", "Docker context",
    "Only in projects with a Compose file or Dockerfile, and only while a context other than default is active.",
    render(dock, env={"DOCKER_CONTEXT": "colima"}))
kubeconfig("hetzner-dev", "apps")
add(K8S, "K2", "Kubernetes, ordinary cluster",
    "Context and namespace in teal. Only in Kubernetes projects, or in a tab after you ran kubectl, k9s, helm, flux …",
    render(k8s, env=K))
kubeconfig("devninjas-oidc")
add(K8S, "K3", "Production: devninjas-oidc",
    "Bold red: a production cluster. The context sets no namespace, so kubectl uses default, "
    "which is dangerous: hence the yellow triangle.", render(k8s, env=K))
kubeconfig("customer-prod-eu", "shop")
add(K8S, "K4", "Other production clusters", "Any context with prod, prd or live in its name is bold red as well.", render(k8s, env=K))
kubeconfig("devninjas-staging")
add(K8S, "K5", "Staging", "Contexts with stag, stage or staging: bold peach. The triangle warns about default here too.",
    render(k8s, env=K))
kubeconfig("kind-lab", "default")
add(K8S, "K6", "Local kind cluster", "kind clusters are grey, as kind:<name>: local and harmless, so no triangle, not even for default.",
    render(k8s, env=K))
kubeconfig("hetzner-dev", "kube-system")
add(K8S, "K7", "Dangerous namespace",
    "A yellow warning triangle before the namespace: one wrong command here can hit the whole cluster. "
    "The list is below.", render(k8s, env=K))
kubeconfig("devninjas-oidc", "kube-system")
add(K8S, "K8", "Dangerous namespace in production", "Both warnings: bold red for the production cluster, the triangle for the namespace.",
    render(k8s, env=K))

add(SYS, "Y1", "Memory nearly full",
    "Only from 95 % RAM use, in pink. (Rendered with threshold 0, so it shows the memory of the moment.)",
    render(HOME, MEM_CFG))
add(SYS, "Y2", "Battery below 30 %", "Yellow, only on battery. (The battery cannot be faked: this shows its look.)",
    render(HOME, battery_cfg(25, "yellow")))
add(SYS, "Y3", "Battery below 10 %", "Bold red. (Its look, as for Y2.)", render(HOME, battery_cfg(8, "bold red")))

add(RES, "E1", "All good", "The last command succeeded within 10 s: only the green arrow.",
    render(clean, args=["--status=0", "--cmd-duration=1200"]))
add(RES, "E2", "Long run", "From 10 s on: an hourglass and the duration, in yellow.",
    render(clean, args=["--status=0", "--cmd-duration=42000"]))
add(RES, "E3", "Very long run", "The unit grows with it: minutes and hours.",
    render(clean, args=["--status=0", "--cmd-duration=3792000"]))
add(RES, "E4", "Error", "A circle with a cross and the exit code; the arrow turns red.", render(clean, args=["--status=1"]))
add(RES, "E5", "Command not found", "A magnifier with a cross and 127 NOTFOUND: no such command, often a typo.",
    render(clean, args=["--status=127"]))
add(RES, "E6", "Not executable", "A no-entry sign and 126 NOPERM: the file exists but may not run.",
    render(clean, args=["--status=126"]))
add(RES, "E7", "Stopped with Ctrl+C", "A grey stop sign and 130: you interrupted it, it is not an error.",
    render(clean, args=["--status=130"]))
add(RES, "E8", "Killed by a signal", "A skull and the signal: 137 SIGKILL (for example the OOM killer), 143 SIGTERM.",
    render(clean, args=["--status=137"]))
add(RES, "E9", "Duration and error", "Both together: the duration first, then the error.",
    render(clean, args=["--status=2", "--cmd-duration=95000"]))
add(RES, "E10", "Background job", "✦ blue with the number of jobs in the background (Ctrl+Z or &).",
    render(clean, args=["--status=0", "--jobs=1"]))
cont = continuation()
add(RES, "E11", "Continuation line",
    "Enter pressed but the command is not complete (\\ at the line end, an open quote): "
    "each further line starts with a grey ∙ instead of the whole prompt.",
    render(clean, args=["--status=0"]) + "kubectl apply \\\n" + cont + "  -f deploy.yaml \\\n" + cont)

kubeconfig("devninjas-oidc", "monitoring")
HERO = render(k8s, env=K, args=["--status=1", "--cmd-duration=73000"])

# ── ANSI → HTML ─────────────────────────────────────────────────────────
BASIC = ["#45475a", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de"]


def ansi_html(s):
    out, st = [], {"fg": None, "bg": None, "b": False}
    pos = 0
    for m in re.finditer(r"\x1b\[([0-9;]*)m", s):
        out.append((s[pos:m.start()], dict(st))); pos = m.end()
        ps = [int(x) if x else 0 for x in m.group(1).split(";")]
        i = 0
        while i < len(ps):
            p = ps[i]
            if p == 0: st = {"fg": None, "bg": None, "b": False}
            elif p == 1: st["b"] = True
            elif p == 22: st["b"] = False
            elif p == 39: st["fg"] = None
            elif p == 49: st["bg"] = None
            elif 30 <= p <= 37: st["fg"] = BASIC[p - 30]
            elif 90 <= p <= 97: st["fg"] = BASIC[p - 90]
            elif p in (38, 48) and i + 4 < len(ps) and ps[i + 1] == 2:
                st["fg" if p == 38 else "bg"] = "#%02x%02x%02x" % tuple(ps[i + 2:i + 5]); i += 4
            elif p in (38, 48) and i + 2 < len(ps) and ps[i + 1] == 5:
                i += 2
            i += 1
        continue
    out.append((s[pos:], dict(st)))
    parts = []
    for text, st in out:
        if not text: continue
        css = ";".join(x for x in (st["fg"] and f"color:{st['fg']}", st["bg"] and f"background:{st['bg']}",
                                   st["b"] and "font-weight:700") if x)
        t = html.escape(text)
        parts.append(f'<span style="{css}">{t}</span>' if css else t)
    return "".join(parts) + '<span class="cur">█</span>'


def font_url(name):
    for d in (REAL_HOME / "Library/Fonts", Path("/Library/Fonts"), REAL_HOME / ".local/share/fonts",
              Path("/usr/share/fonts")):
        hits = list(d.rglob(name)) if d.exists() else []
        if hits: return hits[0].as_uri()
    sys.exit(f"font {name} not found: install Lilex Nerd Font")


TILES = [("hero", HERO)] + [(sid, a) for *_, sid, _, _, a in S]
ICONS = [
    ("", "U+F179", "Operating system (macOS)", "always, first", "text"),
    ("\U000f048d", "U+E0B6 U+F048D U+E0B4", "SSH pill: user@host", "only over SSH", "peach"),
    ("\U000f033e", "U+F033E", "Folder is read-only", "when you cannot write there", "red"),
    ("\U000f0474", "U+F0474", "Training folder / present", "Talks, Workshop, after `present`", "mauve"),
    ("", "U+E0A0", "Git branch", "in repositories", "mauve"),
    ("\U000f0645", "U+F0645", "Branch in a worktree", "in linked worktrees, instead of the branch icon", "mauve"),
    ("⇡", "U+21E1", "Commits ahead", "commits not pushed yet", "green"),
    ("⇣", "U+21E3", "Commits behind", "new commits on the remote", "red"),
    ("\U000f003c", "U+F003C", "Stash", "number of stash entries", "overlay1"),
    ("\U000f03eb", "U+F03EB", "Changed", "number of changed files", "yellow"),
    ("\U000f012c", "U+F012C", "Staged", "number of staged files", "green"),
    ("\U000f0752", "U+F0752", "New (untracked)", "number of new files", "yellow"),
    ("=", "", "Conflict", "files with a merge conflict", "red"),
    ("@", "", "Detached HEAD", "commit hash (and tag) instead of a branch", "peach"),
    ("\U000f04f9", "U+F04F9", "Tag", "detached HEAD on a tag", "peach"),
    ("", "U+E627", "Go", "go.mod in the project", "sapphire"),
    ("\U000f1617", "U+F1617", "Rust", "Cargo.toml in the project", "peach"),
    ("", "U+E718", "Node.js", "package.json without bun.lock", "green"),
    ("", "U+E76F", "Bun", "bun.lock in the project", "flamingo"),
    ("", "U+F308", "Docker context", "Compose file / Dockerfile and a context other than default", "sky"),
    ("\U000f10fe", "U+F10FE", "Kubernetes context (namespace)", "Kubernetes project, or after a k8s command in the tab", "teal"),
    ("\U000f0026", "U+F0026", "Dangerous namespace", "namespace from the list below; never on kind", "yellow"),
    ("\U000f0493", "U+F0493", "direnv loaded", ".envrc active", "overlay1"),
    ("\U000f035b", "U+F035B", "Memory", "from 95 % RAM use", "pink"),
    ("\U000f0083", "U+F0083", "Battery discharging", "below 30 % (yellow), 10 % (red)", "yellow"),
    ("\U000f0084", "U+F0084", "Battery charging", "below the thresholds while charging", "yellow"),
    ("\U000f051a", "U+F051A", "Duration", "the command ran 10 s or longer", "yellow"),
    ("\U000f0159", "U+F0159", "Error", "any other exit code than 0", "red"),
    ("\U000f0980", "U+F0980", "Command not found", "exit code 127", "red"),
    ("\U000f073a", "U+F073A", "Not executable", "exit code 126", "red"),
    ("\U000f068c", "U+F068C", "Killed by a signal", "e.g. 137 SIGKILL, 143 SIGTERM", "red"),
    ("\U000f0666", "U+F0666", "Stopped with Ctrl+C", "exit code 130", "overlay2"),
    ("✦", "U+2726", "Background jobs", "jobs running in the background", "blue"),
    ("❯", "U+276F", "Input", "green: last command fine, red: it failed", "green"),
    ("∙", "U+2219", "Continuation", "the command goes on in this line", "overlay1"),
    ("┌ └─", "U+250C U+2514", "Frame", "ties the two lines together", "surface1"),
    ("│", "U+2502", "Group separator", "only when the group shows something", "surface2"),
]
PAL = dict(re.findall(r"^(\w+) = '(#[0-9a-fA-F]{6})'", CONFIG.read_text(encoding="utf-8"), re.M))

legend_rows = "".join(
    f'<tr><td class="g" style="color:{PAL.get(c, "#cdd6f4")}">{html.escape(i)}</td><td>{html.escape(n)}</td>'
    f'<td class="w">{html.escape(w)}</td></tr>' for i, _, n, w, c in ICONS)
page = f"""<!doctype html><meta charset="utf-8"><style>
@font-face {{ font-family: L; font-weight: 400; src: url("{font_url('LilexNerdFont-Regular.ttf')}"); }}
@font-face {{ font-family: L; font-weight: 700; src: url("{font_url('LilexNerdFont-Bold.ttf')}"); }}
body {{ margin: 0; padding: 12px; background: #11111b; }}
.term {{ display: inline-block; margin: 0 0 12px; background: #181825; color: #cdd6f4; border-radius: 8px;
  padding: 12px 16px; font: 15px/1.2 L, monospace; white-space: pre; }}
.cur {{ color: #cdd6f4; }}
table {{ border-collapse: collapse; background: #181825; color: #cdd6f4; font: 14px/1.4 L, monospace; border-radius: 8px; }}
td {{ padding: 6px 14px; border-bottom: 1px solid #313244; }} .g {{ font-size: 22px; }} .w {{ color: #9399b2; }}
</style>
{"".join(f'<div><pre class="term" id="t-{tid}">{ansi_html(a)}</pre></div>' for tid, a in TILES)}
<table id="t-icons">{legend_rows}</table>"""
(WORK / "tiles.html").write_text(page, encoding="utf-8")

shutil.rmtree(IMG, ignore_errors=True)
IMG.mkdir(parents=True)
from playwright.sync_api import sync_playwright  # noqa: E402

with sync_playwright() as pw:
    browser = pw.chromium.launch(channel="chrome")
    pg = browser.new_page(device_scale_factor=2, viewport={"width": 1500, "height": 900})
    pg.goto((WORK / "tiles.html").as_uri())
    pg.evaluate("document.fonts.ready")
    for tid, _ in TILES + [("icons", "")]:
        pg.locator(f"#t-{tid}").screenshot(path=str(IMG / f"{tid}.png"), omit_background=True)
    browser.close()

# ── README ──────────────────────────────────────────────────────────────
DANGER = [
    ("Kubernetes", "default", "Everything without -n lands here when the context sets no namespace"),
    ("", "kube-*", "System: DNS, networking, often the control plane"),
    ("", "*-system", "Nearly every operator: flux-system, longhorn-system, istio-system, metallb-system, calico-system …"),
    ("", "tigera-*, calico-*, cilium-secrets", "Pod network and ingress certificates"),
    ("", "ingress-nginx, traefik, istio-ingress", "Access from outside"),
    ("", "cert-manager, external-secrets, vault, vault-secrets-operator", "Certificates and secrets"),
    ("", "argocd", "GitOps: deleting can take managed resources with it"),
    ("", "rook-ceph, velero", "Storage and backups: data loss possible"),
    ("", "kyverno, kubewarden, neuvector", "Policies and security: an outage can block deployments"),
    ("Rancher", "cattle-*", "Rancher server, agents, tokens, passwords"),
    ("", "local, fleet-local", "The management cluster: deleting breaks the Rancher installation"),
    ("", "fleet-default, cluster-fleet-*", "Fleet: deleting fleet-default removes its clusters and their bundles"),
    ("", "c-xxxxx, c-m-xxxxxxxx, p-xxxxx", "Internal cluster and project namespaces (only in the shape of Rancher IDs)"),
    ("", "security-scan, rancher-alerting-drivers", "Rancher add-ons"),
    ("OpenShift", "openshift, openshift-*", "Core platform components"),
    ("", "open-cluster-management, open-cluster-management-*, multicluster-engine, local-cluster", "Multi-cluster management (ACM)"),
    ("", "hive, hypershift", "Cluster provisioning and hosted control planes"),
    ("", "cert-manager-operator, external-secrets-operator", "Operators for certificates and secrets"),
]
regex = re.search(r"_k8s_prompt_danger_re='([^']+)'", HOOKS[0].read_text(encoding="utf-8")).group(1)

md = ["<!-- Generated by _docs/prompt/render.py from zsh/.config/starship.toml — edit that script, not this file. -->",
      "",
      "# Shell prompt",
      "",
      "The zsh prompt is [Starship](https://starship.rs) with `zsh/.config/starship.toml`, in the Catppuccin "
      "Mocha colors of Rex, NeoVim and lazygit. It has two lines, tied together by a `┌` / `└─` frame:",
      "",
      "- **Top line: where you are.** Path, Git, language, Docker/Kubernetes and system, each group set off "
      "by a dim `│` that only appears when the group shows something.",
      "- **Bottom line: how the last command went**, right before the input: its duration (from 10 s) and its "
      "exit status, then `❯`.",
      "",
      "![The prompt in a Kubernetes repository: production cluster, last command ran 1m13s and failed](img/hero.png)",
      "",
      "Every picture below is rendered by the real `starship` with this configuration and the real zsh hooks, "
      "in Lilex Nerd Font on the Rex background. The IDs (O3, G4, E7 …) are the ones from the approval round, "
      "so they can be named in issues and chats.",
      "",
      "**Contents:** [Location](#location) · [Git](#git) · [Languages](#languages) · "
      "[Docker and Kubernetes](#docker-and-kubernetes) · [Dangerous namespaces](#dangerous-namespaces) · "
      "[System](#system) · [Result line](#result-line) · [Icons](#icons) · [How it works](#how-it-works)",
      ""]
for g in (LOC, GIT, LANG, K8S, SYS, RES):
    md += [f"## {g}", ""]
    for gg, sid, t, x, _ in S:
        if gg != g: continue
        md += [f"### {sid} · {t}", "", f"![{sid}: {t}](img/{sid}.png)", "", x, ""]
    if g == K8S:
        md += ["### Dangerous namespaces", "",
               "A yellow `\U000f0026` warns before these namespaces, except on local kind clusters. "
               "`*` stands for any text.", "",
               "| Platform | Namespace | What depends on it |", "|---|---|---|"]
        md += [f"| {p} | `{n}` | {w} |".replace("`, `", "`, `") for p, n, w in DANGER]
        md += ["", "The same list as the regular expression in `zsh/conf.d/56-k8s-prompt.zsh`:", "",
               "```", regex, "```", "",
               "The namespace is looked up only after a Kubernetes command (kubectl, k9s, helm, flux, kubens …) "
               "or when a kubeconfig file changes, never on every prompt. Namespaces you installed under "
               "other names are not recognized.", ""]
md += ["## Icons", "", "![All icons with their meaning](img/icons.png)", "",
       "The glyphs in the first column show in a terminal or editor with a Nerd Font.", "",
       "| Icon | Meaning | Shows | Codepoint |", "|---|---|---|---|"]
md += [f"| {i} | {n} | {w} | {c} |" for i, c, n, w, _ in ICONS]
md += ["",
       "## How it works", "",
       "| File | Role |", "|---|---|",
       "| `zsh/.config/starship.toml` | The prompt: layout, icons, colors, thresholds |",
       "| `zsh/conf.d/56-k8s-prompt.zsh` | Shows Kubernetes only where it matters (`STARSHIP_KUBE`) and checks the namespace |",
       "| `zsh/conf.d/57-prompt-variants.zsh` | Picks a variant of the configuration for what Starship cannot tell by itself, sets the SSH pill, `present` |",
       "| `zsh/conf.d/55-rex.zsh` | Rex shell integration (prompt marks, working directory) |",
       "| `_docs/prompt/render.py` | Renders this page |",
       "",
       "Starship has no settings per folder or per repository. So zsh writes variants of the configuration to "
       "`~/.cache/starship/` (the real file with a few lines swapped, regenerated whenever it changes) and "
       "selects one through `STARSHIP_CONFIG` before each prompt:",
       "",
       "- **short**: in `~/Projects/Talks` and `~/Projects/Workshop`, or after `present`: the last two folders behind `\U000f0474`.",
       "- **wt**: in a linked worktree: `\U000f0645` instead of ``.",
       "- **kns** / **kdef**: a dangerous namespace, or none set (so `default`): `\U000f0026` before it.",
       "",
       "`present` / `present off` switches the short path on and off for the current shell, for example while "
       "sharing the screen.",
       "",
       "### Changing the prompt", "",
       "1. Edit `zsh/.config/starship.toml`. Write icons from U+E000–U+F8FF as escapes; see `zsh/AGENTS.md`.",
       "2. Render this page again and look at the pictures:", "",
       "   ```sh", "   uv run _docs/prompt/render.py", "   ```", "",
       "   It needs starship, zsh, git, wt, kubectl, Google Chrome and Lilex Nerd Font.",
       ""]
(DOCS / "README.md").write_text("\n".join(md), encoding="utf-8")
shutil.rmtree(WORK, ignore_errors=True)
print(f"{len(S)} states, {len(ICONS)} icons → {DOCS / 'README.md'}")
for _, sid, _, _, a in S:
    plain = re.sub(r"\x1b\[[0-9;]*m", "", a)
    print(sid, "|", "".join(c if ord(c) < 0xe000 else f"<{ord(c):X}>" for c in plain).replace("\n", " ⏎ "))
