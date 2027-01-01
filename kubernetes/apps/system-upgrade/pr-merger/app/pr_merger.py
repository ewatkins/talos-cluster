#!/usr/bin/env python3
"""Merge Renovate PRs that Hermes rated low or medium risk, and watch each rollout.

There is no AI in here. Hermes reads release notes written by strangers, so it
only gets to post a rating; this job holds the token that can merge, and applies
fixed rules that no release note can talk it out of. Anything else is sent to
Discord, where only the owner's reaction counts.

One update at a time: merge, wait for Flux and the workloads to be healthy, then
move on. If a rollout fails, everything stops until the owner resumes it.

Security fixes are the exception, by the owner's choice: they merge as soon as
their tests pass, whatever the rating, unless the owner put that one on standby.
"""
import hashlib
import json
import os
import re
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

REPO = "ewatkins/talos-cluster"
BOT = "butler-hobbes[bot]"
RUBRIC = "v4"  # keep equal to renovate_review.py
GITHUB = "https://api.github.com"
DISCORD = "https://discord.com/api/v10"
KUBE = os.environ.get("KUBE_URL", "https://kubernetes.default.svc")
SA_DIR = "/var/run/secrets/kubernetes.io/serviceaccount"
TOKEN_FILE = os.environ.get("GITHUB_TOKEN_FILE", "/secrets/github/token")
DISCORD_DIR = os.environ.get("DISCORD_DIR", "/secrets/discord")
STATE_FILE = os.environ.get("STATE_FILE", "/data/state.json")

AUTO_MERGE = {x for x in os.environ.get("AUTO_MERGE", "").split(",") if x}
# Always ask about these: if one breaks, this job may be unable to notice or recover.
ASK_FIRST = tuple(x for x in os.environ.get("ASK_FIRST", "").split(",") if x)
SECURITY_NOW = os.environ.get("SECURITY_NOW", "") == "true"
MIN_AGE = 3600 * int(os.environ.get("MIN_AGE_HOURS", "24"))
REQUIRED_CHECKS = {"Flate - Success", "Image Pull - Success"}
SETTLE = 300          # healthy for this long before an update counts as done
ROLLOUT_LIMIT = 1500  # give up waiting after this long
STALL_NOTICE = 6 * 3600

APPROVE, STANDBY, RESUME = "✅", "⏸️", "▶️"
MARKER = re.compile(r"<!-- hermes-review:([0-9a-f]{16}) risk=(low|medium|high) security=(yes|no) -->")


# --- HTTP -------------------------------------------------------------------

def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read().strip()


def request(url, headers, method="GET", body=None, context=None, raw=False):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"User-Agent": "pr-merger", "Content-Type": "application/json", **headers}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    for attempt in range(4):
        try:
            with urllib.request.urlopen(req, timeout=30, context=context) as resp:
                text = resp.read().decode("utf-8", "replace")
            break
        except urllib.error.HTTPError as exc:
            if exc.code != 429 or attempt == 3:
                raise
            time.sleep(min(float(exc.headers.get("Retry-After") or 1), 10) + 0.2)
    return text if raw else (json.loads(text) if text else None)


def github(path, method="GET", body=None, diff=False):
    accept = "application/vnd.github.diff" if diff else "application/vnd.github+json"
    # Read every time: External Secrets replaces this one-hour token every 30 minutes.
    return request(f"{GITHUB}/repos/{REPO}{path}", {
        "Accept": accept, "Authorization": f"Bearer {read(TOKEN_FILE)}",
        "X-GitHub-Api-Version": "2022-11-28"}, method, body, raw=diff)


def discord(path, method="GET", body=None):
    return request(DISCORD + path, {
        "Authorization": f"Bot {read(os.path.join(DISCORD_DIR, 'token'))}",
        "User-Agent": "DiscordBot (https://github.com/ewatkins/talos-cluster, 1.0)"}, method, body)


def kube(path):
    headers, context = {}, None
    if KUBE.startswith("https:"):
        headers["Authorization"] = f"Bearer {read(SA_DIR + '/token')}"
        context = ssl.create_default_context(cafile=SA_DIR + "/ca.crt")
    return request(KUBE + path, headers, context=context)


# --- Discord ----------------------------------------------------------------

def owner():
    user = read(os.path.join(DISCORD_DIR, "owner"))
    if not re.fullmatch(r"\d{15,21}", user):
        raise RuntimeError("the Discord owner must be exactly one user ID")
    return user


def dm(text, reactions=(), quiet=False):
    """Send the owner a message with no link previews. Returns [channel, message]."""
    channel = discord("/users/@me/channels", "POST", {"recipient_id": owner()})["id"]
    if len(text) > 1990:
        text = text[:1990] + "…"
    sent = discord(f"/channels/{channel}/messages", "POST", {
        "content": text, "flags": 4 | (4096 if quiet else 0),
        "allowed_mentions": {"parse": []}})
    for emoji in reactions:
        try:
            discord(f"/channels/{channel}/messages/{sent['id']}/reactions/"
                    f"{urllib.parse.quote(emoji)}/@me", "PUT")
        except OSError as exc:
            # The owner can still add it by hand. Failing here would lose track of
            # the message and send it again every minute.
            print(f"could not add a reaction: {exc}", flush=True)
        time.sleep(0.5)  # Discord limits how fast reactions can be added
    return [channel, sent["id"]]


def reacted(message, emoji):
    """Whether the owner, not just anyone or the bot, reacted with this emoji."""
    users = discord(f"/channels/{message[0]}/messages/{message[1]}/reactions/"
                    f"{urllib.parse.quote(emoji)}?limit=100")
    return any(u["id"] == owner() for u in users)


# --- Pull requests ----------------------------------------------------------

def fingerprint(title, diff):
    """Same as renovate_review.py: identifies the change, and ignores a plain rebase."""
    lines = [x for x in diff.splitlines()
             if x[:1] in "+-" and not x.startswith(("+++", "---"))]
    return hashlib.sha256("\n".join([RUBRIC, title, *lines]).encode()).hexdigest()[:16]


def is_renovate(pr):
    return (pr["user"]["login"] == BOT and pr["head"]["ref"].startswith("renovate/")
            and (pr["head"].get("repo") or {}).get("full_name") == REPO
            and pr["base"]["ref"] == "main" and not pr.get("draft"))


def find_review(number, mark):
    """Newest review by the bot for exactly this change, as (risk, security, body)."""
    for r in reversed(github(f"/pulls/{number}/reviews?per_page=100")):
        found = MARKER.search(r["body"] or "")
        if (r["user"] or {}).get("login") == BOT and found and found.group(1) == mark:
            return found.group(2), found.group(3) == "yes", r["body"][:found.start()]
    return None


def checks(sha):
    """passed, failed, pending or missing, for this exact commit."""
    runs = github(f"/commits/{sha}/check-runs?per_page=100")["check_runs"]
    if any(r["status"] == "completed"
           and r["conclusion"] not in ("success", "neutral", "skipped") for r in runs):
        return "failed"
    if any(r["status"] != "completed" for r in runs):
        return "pending"
    passed = {r["name"] for r in runs if r["conclusion"] == "success"}
    return "passed" if REQUIRED_CHECKS <= passed else "missing"


def ask_reason(pr, risk, files):
    """Why this PR needs a person, or None when it may merge by itself."""
    if risk not in AUTO_MERGE:
        return f"rated {risk} risk"
    for name in files:
        if not name.startswith(("kubernetes/apps/", "kubernetes/components/")):
            return f"it changes {name}"
        if name.startswith(ASK_FIRST):
            return "it touches a core part of the cluster"
    return None


def age(pr):
    created = datetime.fromisoformat(pr["created_at"].replace("Z", "+00:00"))
    return (datetime.now(timezone.utc) - created).total_seconds()


def request_rebase(pr):
    """Tick Renovate's own checkbox, which also makes the tests run again."""
    body, box = pr.get("body") or "", "- [ ] <!-- rebase-check -->"
    at = body.rfind(box)  # the real one is at the end, below the release notes
    if at < 0:
        return False
    body = body[:at] + box.replace("[ ]", "[x]") + body[at + len(box):]
    github(f"/pulls/{pr['number']}", "PATCH", {"body": body})
    return True


def link(pr):
    return f"<https://github.com/{REPO}/pull/{pr['number']}>"


def plain(text, limit):
    text = re.sub(r"<sub>.*?</sub>", "", text, flags=re.S).replace("&lt;", "<").strip()
    return text if len(text) <= limit else text[:limit].rstrip() + "…"


# --- Cluster ----------------------------------------------------------------

def condition(obj, kind):
    for c in (obj.get("status") or {}).get("conditions") or []:
        if c["type"] == kind:
            return c
    return {}


def unhealthy():
    """{name: reason} for everything in the cluster that is not healthy right now."""
    bad = {}
    for kind, path in (("Kustomization", "/apis/kustomize.toolkit.fluxcd.io/v1/kustomizations"),
                       ("HelmRelease", "/apis/helm.toolkit.fluxcd.io/v2/helmreleases")):
        for o in kube(path)["items"]:
            if o["spec"].get("suspend"):
                continue
            ready = condition(o, "Ready")
            current = (o.get("status") or {}).get("observedGeneration") == o["metadata"]["generation"]
            if ready.get("status") != "True" or not current:
                bad[f"{kind} {o['metadata']['name']}"] = plain(
                    ready.get("message") or "not ready", 200)
    for kind in ("deployments", "statefulsets", "daemonsets"):
        for o in kube(f"/apis/apps/v1/{kind}")["items"]:
            s = o.get("status") or {}
            if kind == "daemonsets":
                want, have = s.get("desiredNumberScheduled", 0), s.get("numberAvailable", 0)
                new = s.get("updatedNumberScheduled", 0)
                if (o["spec"].get("updateStrategy") or {}).get("type") == "OnDelete":
                    new = want
            else:
                want, have = o["spec"].get("replicas", 1), s.get("availableReplicas", 0)
                new = s.get("updatedReplicas", 0)
                if (o["spec"].get("updateStrategy") or {}).get("type") == "OnDelete":
                    new = want
            if have < want or new < want or s.get("observedGeneration") != o["metadata"]["generation"]:
                bad[f"{kind[:-1]} {o['metadata']['namespace']}/{o['metadata']['name']}"] = (
                    f"{have} of {want} available, {new} updated")
    return bad


def deployed(sha):
    """Whether Flux has applied a revision that contains this commit everywhere."""
    repo = kube("/apis/source.toolkit.fluxcd.io/v1/namespaces/flux-system/gitrepositories/talos-cluster")
    revision = repo["status"]["artifact"]["revision"]
    head = revision.rsplit(":", 1)[-1]
    if head != sha and github(f"/compare/{sha}...{head}")["status"] not in ("ahead", "identical"):
        return False
    return all(o["spec"].get("suspend")
               or o["spec"]["sourceRef"]["name"] != "talos-cluster"
               or (o.get("status") or {}).get("lastAppliedRevision") == revision
               for o in kube("/apis/kustomize.toolkit.fluxcd.io/v1/kustomizations")["items"])


# --- Steps ------------------------------------------------------------------

def load():
    try:
        with open(STATE_FILE, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return {"asked": {}, "rebased": {}, "noted": {}, "watch": None, "paused": None}


def save(state):
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(state, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, STATE_FILE)


def watch(state, now):
    w = state["watch"]
    if not w["sha"]:  # the merge call was made, or was about to be
        pr = github(f"/pulls/{w['number']}")
        if not pr["merged"]:
            state["watch"] = None
            return
        w["sha"], w["since"] = pr["merge_commit_sha"], now
        return
    rolled_out = deployed(w["sha"])
    broken = {k: v for k, v in unhealthy().items() if k not in w["before"]}
    if rolled_out and not broken:
        w["healthy"] = w["healthy"] or now
        if now - w["healthy"] >= SETTLE:
            dm(f"✅ **Updated and healthy:** {w['title']}\n<{w['url']}>", quiet=True)
            state["watch"] = None
        return
    w["healthy"] = None
    if now - w["since"] < ROLLOUT_LIMIT:
        return
    what = "\n".join(f"- {k}: {v}" for k, v in list(broken.items())[:6]) or \
        "- Flux has not applied the change yet"
    message = dm(f"🔴 **Update did not become healthy:** {w['title']}\n{what}\n\n"
                 f"**Merging is stopped{', except for security updates' if SECURITY_NOW else ''}.** To undo it, use the Revert button on the PR: "
                 f"<{w['url']}>\nReact {RESUME} when it is fixed to start merging again.", [RESUME])
    state["watch"], state["paused"] = None, {"message": message}


def ask(state, pr, mark, risk, body, reason):
    hand = any(f.startswith(".github/") for f in pr["files"])
    how = ("I can't merge workflow changes, so merge this one on GitHub." if hand else
           f"{APPROVE} merge it   {STANDBY} leave it open")
    message = dm(f"**Update needs your OK** ({reason})\n{pr['title']}\n{link(pr)}\n\n"
                 f"{plain(body, 1400)}\n\n{how}", [] if hand else [APPROVE, STANDBY])
    state["asked"][str(pr["number"])] = {"mark": mark, "title": pr["title"],
                                          "message": message, "hand": hand}


def consider(state, pr, plan=None):
    """Return (rank, pr) when this PR may merge now, else None."""
    key, number = str(pr["number"]), pr["number"]

    def say(text):
        if plan is not None:
            plan.append(f"#{number} {pr['title']}: {text}")

    by_renovate = re.search(r"\*\*Automerge\*\*: Enabled", pr.get("body") or "")
    if by_renovate and not SECURITY_NOW:
        say("left to Renovate, which merges it itself")
        return None
    mark = fingerprint(pr["title"], github(f"/pulls/{number}", diff=True))
    review = find_review(number, mark)
    if not review:
        say("waiting for Hermes' review")
        return None
    risk, security, body = review
    security = security and SECURITY_NOW
    if by_renovate and not security:
        say("left to Renovate, which merges it itself")
        return None
    if state["paused"] and not security:
        return None
    asked = state["asked"].get(key)
    # Standby holds for this version even if the review is redone. Titles name the version.
    if asked and not asked["hand"] and asked.get("title", pr["title"]) == pr["title"] \
            and reacted(asked["message"], STANDBY):
        say("on standby, by you")
        return None
    pr["files"] = [f["filename"] for f in github(f"/pulls/{number}/files?per_page=100")]
    authors = {(c["author"] or {}).get("login") for c in github(f"/pulls/{number}/commits?per_page=100")}
    reason = ask_reason(pr, risk, pr["files"])
    if authors != {BOT}:
        reason = "someone other than Renovate changed the branch"
    elif security and not any(f.startswith(".github/") for f in pr["files"]):
        reason = None

    approved = False
    if reason:
        if not asked or asked["mark"] != mark:
            say(f"{risk}, would ask you ({reason})")
            if plan is None:
                ask(state, pr, mark, risk, body, reason)
            return None
        if asked["hand"] or not reacted(asked["message"], APPROVE):
            return None
        approved = True
    elif not security and age(pr) < MIN_AGE:
        say(f"{risk}, would merge once it is {MIN_AGE // 3600}h old")
        return None

    result = checks(pr["head"]["sha"])
    if result == "passed":
        say(f"{risk}, {'security fix, ' if security else ''}ready to merge")
        pr["security"] = security
        rank = -1 if security else 0 if approved else {"low": 1, "medium": 2}[risk]
        return (rank, pr["created_at"]), pr, approved or security
    say(f"{risk}, tests {result}")
    if plan is not None:
        return None
    if result == "missing" and state["rebased"].get(key) != pr["head"]["sha"]:
        if request_rebase(pr):
            state["rebased"][key] = pr["head"]["sha"]
    if result == "failed" and state["noted"].get(key) != mark:
        dm(f"⚠️ **Tests failed, so I won't merge this:** {pr['title']}\n{link(pr)}")
        state["noted"][key] = mark
    return None


def merge(state, pr, approved, now):
    before = unhealthy()
    if before and not approved:
        # Merging now would make it unclear what broke what.
        state["stalled"] = state.get("stalled") or {"since": now, "told": False}
        if now - state["stalled"]["since"] > STALL_NOTICE and not state["stalled"]["told"]:
            names = "\n".join(f"- {k}: {v}" for k, v in list(before.items())[:6])
            dm(f"⏳ **Automatic updates are waiting** because these are unhealthy:\n{names}")
            state["stalled"]["told"] = True
        return
    state["stalled"] = None
    state["watch"] = {"number": pr["number"], "title": pr["title"], "url": link(pr)[1:-1],
                      "sha": None, "since": now, "healthy": None, "before": sorted(before)}
    save(state)  # first, so a crash right after merging still gets watched
    try:
        # `sha` makes GitHub refuse if anything was pushed since the checks above.
        github(f"/pulls/{pr['number']}/merge", "PUT",
               {"sha": pr["head"]["sha"], "merge_method": "squash"})
        print(f"merged #{pr['number']} {pr['title']}", flush=True)
        if pr["security"]:
            dm(f"🔒 **Security update merged right away:** {pr['title']}\n{link(pr)}")
    except urllib.error.HTTPError as exc:
        print(f"GitHub refused to merge #{pr['number']}: {exc.code}", flush=True)


def tick(state, now):
    if state["watch"]:
        return watch(state, now)
    if state["paused"]:
        if reacted(state["paused"]["message"], RESUME):
            state["paused"] = None
            dm("▶️ Merging is on again.", quiet=True)
        elif not SECURITY_NOW:
            return None
    pulls = github("/pulls?state=open&per_page=100")
    numbers = {str(p["number"]) for p in pulls}
    for name in ("asked", "rebased", "noted"):
        state[name] = {k: v for k, v in state[name].items() if k in numbers}
    ready = []
    for pr in filter(is_renovate, pulls):
        found = consider(state, pr)
        save(state)  # a message that was sent must not be sent again
        if found:
            ready.append(found)
    if ready:
        _, pr, approved = min(ready, key=lambda x: x[0])
        merge(state, pr, approved, now)
    return None


def main():
    if "--plan" in sys.argv:  # read-only: show what would happen
        plan = []
        for pr in filter(is_renovate, github("/pulls?state=open&per_page=100")):
            consider(load(), pr, plan)
        print("\n".join(plan))
        print("unhealthy now:", unhealthy() or "nothing")
        return
    state = load()
    while True:
        try:
            tick(state, time.time())
            save(state)
        except (OSError, ValueError, KeyError, TypeError, RuntimeError) as exc:
            # Never merge on a guess: give up on this round and look again.
            print(f"{type(exc).__name__}: {exc}", flush=True)
        time.sleep(60)


if __name__ == "__main__":
    main()
