#!/usr/bin/env python3
"""Write a blog post for each push to GitHub.

  scripts/push-posts.py new "Title of the post"    one post for every commit since the last post,
                                                   pushed or not: run this, commit blog/, push
  scripts/push-posts.py backfill TITLES            one post for every push git remembers
                                                   (TITLES: "number|title" lines, for better titles)

A post says when the push happened, links the articles it added or changed, and links the
commits on GitHub. Posts are blog/update-NNNN.md, numbered in the order of the pushes.
Posts that exist are never overwritten.
"""
import glob, json, os, re, subprocess, sys, tomllib
from datetime import datetime

REPO = "https://github.com/realderekstevens/buckbreaker.com"
MANY = 30  # above this many articles, list the issues instead
os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PAPERS = tomllib.load(open("papers.toml", "rb"))["papers"]


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def article(path):
    """(date, paper code, url, title) of an article that is still there, or None."""
    m = re.fullmatch(r"articles/(\d{4})/(\d\d)/(\d\d)/([^/]+)/([^/]+)\.md", path)
    if not m or not os.path.exists(path):
        return None
    y, mo, d, code, slug = m.groups()
    front = tomllib.loads(open(path, encoding="utf-8").read().split("+++")[1])
    return (f"{y}-{mo}-{d}", code, f"/{y}/{mo}/{d}/{code}/{slug}/", front["title"])


def day(iso):
    return datetime.fromisoformat(iso).strftime("%B %-d, %Y")


def paper(code):
    return PAPERS.get(code, {}).get("name", code)


def esc(s):
    return re.sub(r"([\[\]*_`])", r"\\\1", s)


def listing(arts):
    out = []
    groups = {}
    for a in arts:
        groups.setdefault(a[:2], []).append(a)
    for (date, code), group in sorted(groups.items()):
        issue = f"[{paper(code)}, {day(date)}](/{date.replace('-', '/')}/{code}/)"
        if len(arts) > MANY:
            out.append(f"- {issue}: {len(group)} article{'s' if len(group) > 1 else ''}")
        else:
            out += [f"**{issue}**", ""] + [f"- [{esc(t)}]({u})" for _, _, u, t in group] + [""]
    return "\n".join(out).strip()


def plural(n, word):
    return f"{n} {word}{'' if n == 1 else 's'}"


def summary(added, changed):
    parts = []
    if added:
        parts.append(plural(len(added), "new article"))
    if changed:
        parts.append(f"{plural(len(changed), 'article')} updated")
    if not parts:
        return "Work on the site itself; no new articles in this one."
    issues = sorted({a[:2] for a in (added or changed)})
    where = f", from {paper(issues[0][1])} of {day(issues[0][0])}" if len(issues) == 1 else ""
    return " and ".join(parts) + where + "."


def write(number, when, span, title):
    path = f"blog/update-{number:04d}.md"
    if os.path.exists(path):
        return False
    commits = [l.split("|", 1) for l in git("log", "--reverse", "--format=%H|%s", span).splitlines()]
    changed_paths = lambda kind: git("log", "--name-only", f"--diff-filter={kind}", "--format=", span, "--", "articles").split("\n")
    new = {p for p in changed_paths("A") if p}
    old = {p for p in changed_paths("M") if p} - new
    added = [a for a in map(article, sorted(new)) if a]
    changed = [a for a in map(article, sorted(old)) if a]
    s = summary(added, changed)
    q = lambda v: json.dumps(v, ensure_ascii=False)
    body = [f"+++\ntitle   = {q(title)}\ndate    = {q(when[:10])}\ntime    = {q(when[11:16])}\nsummary = {q(s)}\n+++\n", s, ""]
    if added:
        body += ["## New articles", "", listing(added), ""]
    if changed:
        body += ["## Updated articles", "", listing(changed), ""]
    body += ["## On GitHub", ""]
    body += [f"- [{esc(subject)}]({REPO}/commit/{h})" for h, subject in commits]
    open(path, "w", encoding="utf-8").write("\n".join(body) + "\n")
    return True


def backfill(titles_file):
    titles = dict(l.rstrip("\n").split("|", 1) for l in open(titles_file, encoding="utf-8") if "|" in l)
    log = git("reflog", "show", "origin/main", "--date=iso", "--format=%H|%gd|%gs").splitlines()
    pushes = [l.split("|") for l in reversed(log) if l.endswith("update by push")]
    prev, wrote = None, 0
    for n, (h, ref, _) in enumerate(pushes, 1):
        when = re.search(r"\{(.*)\}", ref)[1]
        title = titles.get(str(n)) or git("log", "-1", "--format=%s", h).strip()
        wrote += write(n, when, f"{prev}..{h}" if prev else h, title)
        prev = h
    print(f"{len(pushes)} pushes, {wrote} posts written")


def new(title):
    span = git("log", "-1", "--format=%H", "--", "blog").strip() + "..HEAD"
    if not git("log", "--format=%H", span).strip():
        sys.exit("nothing to post: no commit since the last post")
    n = max([int(p[-7:-3]) for p in glob.glob("blog/update-????.md")] or [0]) + 1
    write(n, datetime.now().isoformat(" "), span, title)
    print(f"blog/update-{n:04d}.md")


if len(sys.argv) == 3 and sys.argv[1] == "new":
    new(sys.argv[2])
elif len(sys.argv) == 3 and sys.argv[1] == "backfill":
    backfill(sys.argv[2])
else:
    sys.exit(__doc__)
