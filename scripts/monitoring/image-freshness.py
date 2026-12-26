#!/usr/bin/env python3
"""
image-freshness.py — alert when container images fall behind.

  pending  A newer image has existed for PENDING_DAYS but is not running. For
           services updated by hand it needs a review; for the automatic ones it
           means the update keeps failing. Reminder every REMIND_DAYS.
  stale    The newest image is itself STALE_DAYS old: the publisher may have
           stopped releasing. grafana/grafana-oss and gcr.io/cadvisor both froze
           while `latest` still looked fine. One alert per image.
  error    A registry has not answered FAIL_RUNS runs in a row. One alert.

It asks the registries for manifests only (no layers are pulled) and changes no
containers. Pinned images are compared with the tag in TRACK.

Without --apply it prints the result: no push, no saved state.
"""
import argparse
import fcntl
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import requests

PENDING_DAYS = 7
STALE_DAYS = 60
REMIND_DAYS = 14
FAIL_RUNS = 3
TIMEOUT = 20
LIB_SH = Path(__file__).resolve().parent.parent / "lib.sh"
LOG_DIR = Path(os.environ.get("LOG_DIR", Path.home() / "logs"))
STATE_FILE = LOG_DIR / ".image_freshness_state.json"
LOCK_FILE = Path(os.environ.get("LOCK_DIR", "/run/lock")) / "image_freshness.lock"
# Pinned version -> the tag that shows the publisher's newest stable release.
TRACK = {
    "ghcr.io/immich-app/immich-server": "v3",
    "ghcr.io/google/cadvisor": "latest",
    "utkuozdemir/nvidia_gpu_exporter": "latest",
}
# No registry to ask, only the age is checked: local builds, and Immich ML, which
# has no moving v3 tag for CUDA and is always updated together with the server.
LOCAL = {"cloudflare-egress", "ghcr.io/immich-app/immich-machine-learning"}
ACCEPT = ", ".join((
    "application/vnd.oci.image.index.v1+json",
    "application/vnd.docker.distribution.manifest.list.v2+json",
    "application/vnd.oci.image.manifest.v1+json",
    "application/vnd.docker.distribution.manifest.v2+json",
))


def parse_ref(ref: str) -> tuple[str, str, str]:
    """(registry, repository, tag), without any @sha256 pin."""
    ref = ref.split("@", 1)[0]
    head, _, rest = ref.partition("/")
    if rest and ("." in head or ":" in head or head == "localhost"):
        registry, path = head, rest
    else:
        registry, path = "docker.io", ref
    name, _, tag = path.partition(":")
    if registry == "docker.io" and "/" not in name:
        name = "library/" + name
    return registry, name, tag or "latest"


def tracked(ref: str) -> tuple[str, str, str]:
    registry, name, tag = parse_ref(ref)
    key = name if registry == "docker.io" else f"{registry}/{name}"
    return registry, name, TRACK.get(key, tag)


def parse_time(value: str | None) -> datetime | None:
    """The image's build time; None for absurd values (reproducible builds say 1970)."""
    if not value:
        return None
    try:
        when = datetime.fromisoformat(re.sub(r"\.\d+", "", value).replace("Z", "+00:00"))
    except ValueError:
        return None
    return when if when.tzinfo and when.year >= 2015 else None


class Registry:
    def __init__(self):
        self.session = requests.Session()
        self.tokens = {}

    def request(self, method: str, registry: str, name: str, path: str, accept: str = ACCEPT):
        host = "registry-1.docker.io" if registry == "docker.io" else registry
        headers = {"Accept": accept}
        if (registry, name) in self.tokens:
            headers["Authorization"] = "Bearer " + self.tokens[registry, name]
        r = self.session.request(method, f"https://{host}/v2/{name}/{path}", headers=headers,
                                 timeout=TIMEOUT, allow_redirects=True)
        if r.status_code == 401 and "Authorization" not in headers:
            fields = dict(re.findall(r'(\w+)="([^"]*)"', r.headers.get("WWW-Authenticate", "")))
            if not fields.get("realm", "").startswith("https://"):
                r.raise_for_status()
            t = self.session.get(fields["realm"], timeout=TIMEOUT, params={
                "service": fields.get("service", ""), "scope": f"repository:{name}:pull"})
            t.raise_for_status()
            body = t.json()
            self.tokens[registry, name] = body.get("token") or body["access_token"]
            return self.request(method, registry, name, path, accept)
        r.raise_for_status()
        return r

    def digest(self, registry: str, name: str, tag: str) -> str:
        value = self.request("HEAD", registry, name, f"manifests/{tag}").headers.get("Docker-Content-Digest", "")
        if not value.startswith("sha256:"):
            raise ValueError("the registry returned no digest")
        return value

    def created(self, registry: str, name: str, digest: str) -> datetime | None:
        doc = self.request("GET", registry, name, f"manifests/{digest}").json()
        if "manifests" in doc:
            child = next(m for m in doc["manifests"] if m.get("platform", {}).get("os") == "linux"
                         and m["platform"].get("architecture") == "amd64")
            doc = self.request("GET", registry, name, f"manifests/{child['digest']}").json()
        blob = self.request("GET", registry, name, f"blobs/{doc['config']['digest']}", "*/*").json()
        return parse_time(blob.get("created"))


def docker(*args: str) -> str:
    return subprocess.run(["docker", *args], check=True, capture_output=True, text=True, timeout=60).stdout


def running() -> list[dict]:
    ids = docker("ps", "-q").split()
    if not ids:
        raise RuntimeError("no running containers")
    containers = json.loads(docker("inspect", *ids))
    images = {i["Id"]: i for i in json.loads(
        docker("image", "inspect", *sorted({c["Image"] for c in containers})))}
    rows = []
    for c in containers:
        image = images[c["Image"]]
        ref = c["Config"]["Image"]
        rows.append({"service": c["Name"].lstrip("/"), "ref": ref, "id": c["Image"],
                     "digests": [d.split("@", 1)[1] for d in image.get("RepoDigests") or []],
                     "created": parse_time(image.get("Created")),
                     "local": ref.split(":")[0] in LOCAL})
    return sorted(rows, key=lambda r: r["service"])


def evaluate(row: dict, old: dict, registry: Registry, now: datetime) -> tuple[dict, str, int]:
    """New state, status (ok, pending, stale or error) and a value: days, or failures in a row."""
    state = dict(old) if old.get("image") == row["id"] else {"image": row["id"]}
    state["seen"] = state.get("seen") or now.isoformat()
    if not row["local"]:
        try:
            where = tracked(row["ref"])
            remote = registry.digest(*where)
            if remote not in row["digests"]:
                # Keep the first sighting even if more versions follow it.
                state["pending"] = state.get("pending") or now.isoformat()
                since = datetime.fromisoformat(state["pending"])
                made = registry.created(where[0], where[1], remote)
                state["fails"] = 0
                return state, "pending", (now - min(since, made or since)).days
        except (requests.RequestException, ValueError, KeyError, StopIteration) as e:
            state["fails"] = state.get("fails", 0) + 1
            state["error"] = type(e).__name__
            return state, "error", state["fails"]
        state["fails"] = 0
        state.pop("pending", None)
        state.pop("pending_notified", None)
    since = row["created"] or datetime.fromisoformat(state["seen"])
    age = (now - since).days
    return state, "stale" if age >= STALE_DAYS else "ok", age


def due(state: dict, status: str, value: int, now: datetime) -> bool:
    if status == "pending":
        last = state.get("pending_notified")
        return value >= PENDING_DAYS and (
            not last or now - datetime.fromisoformat(last) >= timedelta(days=REMIND_DAYS, hours=-1))
    if status == "stale":
        return not state.get("stale_notified")
    if status == "error":
        return value >= FAIL_RUNS and not state.get("error_notified")
    return False


def message(groups: dict[str, list[str]]) -> str:
    titles = {"pending": f"A newer version has waited at least {PENDING_DAYS} days:",
              "stale": f"No new version for at least {STALE_DAYS} days (is it still maintained?):",
              "error": f"The registry has not answered ({FAIL_RUNS} runs in a row):"}
    return "\n\n".join(titles[k] + "\n" + ", ".join(groups[k]) for k in titles if groups.get(k))


def notify(msg: str) -> bool:
    return subprocess.run(["bash", "-c", '. "$1" && ntfy_send "$2" "$3" default package', "_", str(LIB_SH),
                           "Container images to review", msg], timeout=30).returncode == 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Alert on outdated and abandoned container images")
    ap.add_argument("--apply", action="store_true", help="send the push and save state")
    apply = ap.parse_args().apply
    if apply:
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        lock = open(LOCK_FILE, "a")  # held until the process exits
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("already running")
            return 0
    now = datetime.now(timezone.utc)
    print(f"[{now:%Y-%m-%d %H:%M} UTC] image-freshness{'' if apply else ' (dry run)'}")
    try:
        old = json.loads(STATE_FILE.read_text())
    except FileNotFoundError:
        old = {}
    registry, new, groups, marks = Registry(), {}, {}, []
    for row in running():
        name = row["service"]
        state, status, value = evaluate(row, old.get(name, {}), registry, now)
        if status != "error":
            state.pop("error", None)
            state.pop("error_notified", None)
        new[name] = state
        alarm = due(state, status, value, now)
        if status != "ok":
            unit = "failures in a row" if status == "error" else "days"
            print(f"  {status:8}{name}: {value} {unit}{' -> alert' if alarm else ''}")
        if alarm:
            groups.setdefault(status, []).append(name if status == "error" else f"{name} ({value} d)")
            marks.append((state, status + "_notified"))
    print(f"  {len(new)} containers checked")
    if not apply:
        if groups:
            print("Would send:\n" + message(groups))
        return 0
    failed = False
    if groups:
        # Marked as alerted only if ntfy accepted it; otherwise the next run retries.
        if notify(message(groups)):
            for state, key in marks:
                state[key] = now.isoformat()
        else:
            print("ntfy did not accept the push", file=sys.stderr)
            failed = True
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(new, indent=1, sort_keys=True) + "\n")
    tmp.replace(STATE_FILE)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
