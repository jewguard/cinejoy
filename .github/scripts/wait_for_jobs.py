import json
import os
import subprocess
import sys
import time

FIRST_LOOK, PAUSE, LIMIT, TRIES = 45, 3, 40 * 60, 5


def ask(repo, run, attempt):
    path = f"repos/{repo}/actions/runs/{run}/attempts/{attempt}/jobs?per_page=100"
    return json.loads(subprocess.run(["gh", "api", path], capture_output=True, text=True, check=True, timeout=30).stdout)


def state(answer, wanted):
    jobs = answer["jobs"]
    if answer["total_count"] != len(jobs):
        raise ValueError("the list of jobs is cut short")
    found = {}
    for name in wanted:
        same = [job for job in jobs if job["name"] == name]
        if len(same) > 1:
            raise ValueError(f"two jobs are called {name}")
        found[name] = "missing" if not same else (same[0]["conclusion"] or "no result") if same[0]["status"] == "completed" else "running"
    return found


def wait(wanted, look, sleep=time.sleep, clock=time.monotonic):
    end, misses, shown = clock() + LIMIT, 0, None
    sleep(FIRST_LOOK)
    while True:
        try:
            found = state(look(), wanted)
            misses = 0
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError) as error:
            misses += 1
            print(f"could not read the jobs, {type(error).__name__}", flush=True)
            if misses == TRIES:
                return False
            found = None
        if found and found != shown:
            print(", ".join(f"{name} {result}" for name, result in found.items()), flush=True)
            shown = found
        if found and all(result == "success" for result in found.values()):
            return True
        if found and any(result not in ("success", "running", "missing") for result in found.values()):
            return False
        if clock() > end:
            print("the jobs took too long")
            return False
        sleep(PAUSE)


def main(wanted):
    if not wanted:
        print("name the jobs to wait for")
        return 1
    env = os.environ
    return 0 if wait(wanted, lambda: ask(env["GITHUB_REPOSITORY"], env["GITHUB_RUN_ID"], env["GITHUB_RUN_ATTEMPT"])) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
