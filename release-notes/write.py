#!/usr/bin/env python3
"""Writes a release's notes from the PRs merged since the previous release, so nobody has to.

    release-notes/write.py 0.6.0            prints the notes (Markdown) for v0.6.0
    release-notes/write.py --release-pr     on release-please's release PR branch: writes release-notes/<version>.md and
                                            commits it, unless notes for that version are already on main
    release-notes/write.py --self-test      checks the rules below

The rules: every commit since the last v* tag is one line, sorted by its Conventional Commit type: feat → New,
perf → Improved, fix → Fixed. Chores, CI, docs, refactors, builds and tests are left out. A line is the commit's
subject, cleaned into a sentence. A PR can write one line for all its commits instead, with `Release note: <text>`
in its description (Markdown, e.g. `**A cleaner toast.** It springs in.`), or leave them out with
`Release note: none`.

Needs git history with tags, and `gh` (logged in, or GH_TOKEN set). Python standard library only.
"""
import json, re, subprocess, sys

APP = "Cubby"
SECTIONS = [("feat", "New"), ("perf", "Improved"), ("fix", "Fixed")]
TYPE = re.compile(r"^(\w+)(\([^)]*\))?!?:\s*(.+)$")
NOTE = re.compile(r"^\s*release note:\s*(.+?)\s*$", re.I | re.M)


def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout.strip()


def kind(subject):
    """The release section a commit belongs in (feat → New…), or None for one that isn't user-facing."""
    m = TYPE.match(subject)
    return m.group(1) if m and m.group(1) in dict(SECTIONS) else None


def sentence(subject):
    """'feat(settings): settings on NightKit, and more' → 'Settings on NightKit, and more.'"""
    m = TYPE.match(subject)
    text = (m.group(3) if m else subject).strip().rstrip(".")
    return text[:1].upper() + text[1:] + "."


def compose(version, commits, prs=()):
    """`commits`: (sha, subject) for every non-merge commit in the release. `prs`: merged PRs (body, commit shas);
    a PR's `Release note:` line replaces all of its commits' lines, and `Release note: none` drops them."""
    groups = {t: [] for t, _ in SECTIONS}

    def add(t, text):
        if t and text and text not in groups[t]:
            groups[t].append(text)

    covered = set()
    for pr in prs:
        m = NOTE.search(pr.get("body") or "")
        if not m:
            continue
        shas = set(pr.get("shas", []))
        covered |= shas
        if m.group(1).lower().rstrip(".") != "none":
            types = {kind(s) for sha, s in commits if sha in shas} | {kind(pr.get("title", ""))}
            add(next((t for t, _ in SECTIONS if t in types), "feat"), m.group(1))
    for sha, subject in commits:
        if sha not in covered and not subject.startswith("chore(main): release"):
            add(kind(subject), sentence(subject))
    out = [f"# {APP} {version}", ""]
    for t, heading in SECTIONS:
        if groups[t]:
            out += [f"## {heading}", "", *[f"- {s}" for s in groups[t]], ""]
    if len(out) == 2:
        out += ["Small improvements behind the scenes.", ""]
    return "\n".join(out)


def history(version):
    """Every non-merge commit since the last release before `version`, and the PRs merged in that range that carry
    a `Release note:` line (merge commits, or squash merges' "(#N)")."""
    tags = run("git", "tag", "--merged", "HEAD", "--sort=-v:refname", "--list", "v*").split()
    prev = next((t for t in tags if t != f"v{version}"), None)
    span = f"{prev}..HEAD" if prev else "HEAD"
    commits = [tuple(l.split(" ", 1)) for l in run("git", "log", "--no-merges", "--format=%H %s", span).splitlines()][::-1]
    log = run("git", "log", "--first-parent", "--format=%s", span)
    prs = []
    for n in dict.fromkeys(a or b for a, b in re.findall(r"^Merge pull request #(\d+)|\(#(\d+)\)$", log, re.M)):
        pr = json.loads(run("gh", "pr", "view", n, "--json", "title,body,commits"))
        if NOTE.search(pr.get("body") or ""):
            prs.append({"title": pr["title"], "body": pr["body"], "shas": [c["oid"] for c in pr["commits"]]})
    return commits, prs


def version_on_branch():
    text = open("Resources/Version.xcconfig").read()
    return re.search(r"MARKETING_VERSION = ([0-9.]+)", text).group(1)


def release_pr():
    """On the release PR's branch: write and commit this version's notes, unless main already has some."""
    version = version_on_branch()
    path = f"release-notes/{version}.md"
    if subprocess.run(["git", "cat-file", "-e", f"origin/main:{path}"], capture_output=True).returncode == 0:
        print(f"{path} is on main already: leaving it")
        return
    with open(path, "w") as f:
        f.write(compose(version, *history(version)))
    run("git", "add", path)
    if run("git", "status", "--porcelain", path):
        run("git", "commit", "-m", f"chore: release notes for {version}")
        run("git", "push")
    print(open(path).read())


def self_test():
    commits = [
        ("a", "feat: Settings on NightKit"),
        ("b", "fix(toast): undo works from the toast"),
        ("c", "build: move to an Xcode project"),
        ("d", "feat: toast polish"), ("e", "fix: toast typo"),      # one PR, with its own line
        ("f", "feat: internal flag"),                               # a PR that opts out
        ("g", "perf: faster search."),
        ("h", "chore(main): release 0.6.0"),
        ("i", "feat: Settings on NightKit"),                        # duplicate subject
        ("j", "Fix a thing without a type"),
    ]
    prs = [{"title": "Toast polish", "body": "Release note: **A cleaner toast.** It springs in.", "shas": ["d", "e"]},
           {"title": "feat: internal flag", "body": "Some text\nrelease note: None.", "shas": ["f"]}]
    got = compose("0.6.0", commits, prs)
    want = "\n".join([
        "# Cubby 0.6.0", "",
        "## New", "", "- **A cleaner toast.** It springs in.", "- Settings on NightKit.", "",
        "## Improved", "", "- Faster search.", "",
        "## Fixed", "", "- Undo works from the toast.", "",
    ])
    assert got == want, f"got:\n{got}\nwant:\n{want}"
    assert compose("0.6.1", [("x", "chore: tidy")]).endswith("Small improvements behind the scenes.\n")
    print("release notes self-test passed")


if __name__ == "__main__":
    arg = sys.argv[1] if len(sys.argv) > 1 else ""
    if arg == "--self-test":
        self_test()
    elif arg == "--release-pr":
        release_pr()
    elif re.fullmatch(r"[0-9.]+", arg):
        print(compose(arg, *history(arg)), end="")
    else:
        sys.exit(__doc__)
