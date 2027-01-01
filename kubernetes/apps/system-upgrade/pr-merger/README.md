# pr-merger

Merges Renovate PRs that [Hermes](../../ai/hermes) rated low or medium risk, watches the rollout, and asks on Discord about the rest. Plain code, no AI.

| Situation | What happens |
| --- | --- |
| Low or medium risk, 24 hours old, tests passed, cluster healthy | Merged, then watched |
| High risk, or a path in `ASK_FIRST` | Discord message: ✅ merges, ⏸️ leaves it open |
| No test results | Renovate is asked to rebase, which runs the tests again |
| Tests failed | Never merged, one Discord message |
| Renovate automerge is on for it | Left to Renovate, and not watched |
| Rollout not healthy after 25 minutes | Discord message, and all merging stops until ▶️ |

- **One at a time.** The next update starts only after Flux, every HelmRelease and every workload have been healthy for 5 minutes.
- **It does not revert.** Some updates migrate data and cannot simply be undone.
- **To stop automatic merging,** set `AUTO_MERGE` to an empty string in `app/deployment.yaml`. It then asks about every PR.
- **Why it is separate from Hermes:** Hermes reads untrusted text and has a terminal. It can post a rating but cannot merge. A wrong or manipulated rating can at worst merge a real Renovate PR outside `ASK_FIRST` that passed its tests.

`python3 pr_merger.py --plan` prints what it would do without changing anything. Run the tests with `python3 -m unittest discover -s tests` from this folder.
