# Demo video script (about 3 minutes)

Judges score the demo on whether it clearly shows **the problem, the build, and Flagsmith's role**. Record your terminal on the left and the Flagsmith dashboard on the right.

## Before you record

```bash
scripts/selfhost.sh start
eval "$(scripts/seed.sh | grep ^export)"
export FLAGWARDEN_SAFE_ENVS=development
cd demo-app && claude      # plugin installed: /plugin install flagwarden@flagwarden
```

Open the Flagsmith dashboard (http://localhost:8000, or your Flagsmith Cloud project) on the **production** environment. Make the terminal font large.

---

## 0:00–0:20 The problem
**Screen:** cover image, then the Flagsmith dashboard.
**Say:** "Feature flags make releases safe, but running them is manual: ramping rollouts, hunting for the flag that broke production, cleaning up flag debt. Agents could do this, but nobody wants an agent flipping production flags unsupervised. Flagwarden is a Claude Code plugin for Flagsmith: Claude does the flag work, and you approve every production change."

## 0:20–0:40 What's installed
**Type:** `/flagwarden:flags production`
**Say:** "It's built on the official Flagsmith CLI. Four skills, six commands. Here are our flags in production, one compact line each."

## 0:40–1:30 Gradual rollout (the main scene)
**Type:** `/flagwarden:rollout new_checkout production`
**Show:**
1. Claude records the rollback point and proposes the stages 5 → 25 → 50 → 100.
2. **The Claude Code permission prompt appears.** Point at it: "This isn't Claude being polite. Our hook forces this prompt for Flagsmith writes, and it shows the exact command."
3. Approve. Switch to the dashboard: the `rollout-new_checkout` segment override now exists.
4. Claude checks the split with `flagsmith evaluate`. Approve the next stage, 25%.
5. Say "something looks off, roll back". Claude rolls back to 0% after one more approval.

## 1:30–2:00 Kill switch
**Type:** `/flagwarden:kill "dark mode makes the settings page crash" production`
**Show:** Claude searches the code, finds `dark_mode`, and shows why it's the likely cause. One approval, then the flag is off. Show it off in the dashboard. Claude prints the one-line restore command.

## 2:00–2:25 Cleanup and experiment (quick)
**Type:** `/flagwarden:cleanup legacy_banner`
**Show:** the diff that hardcodes the served path, and Claude refusing to delete the flag until the PR is merged.
**Say:** "And `/flagwarden:experiment` runs a full A/B test the same way: hypothesis, variants, metric, start, then rolling out the winner you choose, with an approval at each write."

## 2:25–2:45 Audit and safety
**Type:** `/flagwarden:audit`
**Show:** the log of every ask, deny and ran event. Optionally run `FLAGWARDEN_PROD_POLICY=deny` and try a write to show it blocked.

## 2:45–3:00 Wrap
**Screen:** the token table in docs/token-report.md.
**Say:** "Everything read-only is automatic; every write asks. In our test runs the agent read 96% fewer tokens than with JSON output. Tested against self-hosted Flagsmith. Install it with two commands from github.com/Syed-Umair/flagwarden."

---

### Token count to show (Track 04)
Run `tools/token-count.sh` and show the table. Quote the headline reduction from `docs/token-report.md`.
