# Token report: what the agent reads per skill run

Measured on 2026-11-29 against the local self-hosted Flagsmith used in `docs/e2e-report.md`,
using `@anthropic-ai/tokenizer` (same tokenizer as `tools/token-count.sh`). Every number counts the
**CLI output the agent reads**: stdout plus stderr, including the `✓ ...` lines. It does not count
the commands the agent writes.

- **Flagwarden**: the exact commands from the final `SKILL.md` files (`--jq` projections, `--yes --jq .id/.enabled` on writes).
- **CLI JSON**: the same reads with `--json` and no `--jq`. For writes, the default human output
  (`flag enable` without `--jq` prints a 9-line flag block, and `segment create/update` print the rule tree).
- **Raw REST**: the same information from the Admin/SDK REST API with curl, the way an agent
  without the CLI would get it. For example, a flag list needs `featurestates` and `features` to join names.

Flagwarden's output also includes writes that have no raw counterpart (for example `flag delete`'s `✓` line),
so the percentages below are conservative.

| Run | Flagwarden | CLI JSON | Raw REST | vs CLI JSON | vs REST |
|---|---:|---:|---:|---:|---:|
| `/flags` (dev + prod) | 62 | 612 | 1,934 | -90% | -97% |
| rollout: 5→25→50→100 + rollback, 5 probe runs | 269 | 17,980 | 205,276 | -98.5% | -99.9% |
| rollout without the probe loop | ~253 | ~1,980 | ~2,075 | -87% | -88% |
| kill switch: find, disable 2, verify 3, restore | 282 | 1,032 | 3,232 | -73% | -91% |
| flag cleanup: candidates, age, grep, PR, archive, delete | 223 | 2,112 | 3,546 | -89% | -94% |
| experiment: create, metric, experiment, start, results, complete | 126 | 1,909 | 2,030 | -93% | -94% |
| **Total (all five runs)** | **962** | **23,645** | **216,018** | **-96%** | **-99.6%** |

The probe loop is the biggest single saving. Measuring a split over 100 identities costs
**2 tokens** with `--jq .enabled | grep -c true`, against **3,200** for `eval --json` and about **41,000** for
REST `/identities/` calls. The REST response carries every flag for every identity.

## Fixed cost: loading the plugin

From `claude --plugin-dir . plugin details flagwarden` (estimates):

| | always-on | on invoke |
|---|---:|---:|
| whole plugin (4 skills, 6 commands; hooks cost 0) | ~496 | |
| flagsmith-experiment | ~110 | ~980 |
| flagsmith-rollout | ~90 | ~700 |
| flagsmith-flag-cleanup | ~100 | ~710 |
| flagsmith-kill-switch | ~80 | ~590 |

`tools/token-count.sh` (exact tokenizer, whole file) gives 1,243 / 929 / 915 / 789 tokens. The e2e fixes
added about 300 tokens across the four skills (stateless rollout rules, segment reuse check, age filter,
null-safe experiment results).

## Reproduce

The numbers come from a scratch harness (not shipped) that ran the e2e flows. Each step pairs the lean
command with its `--json` and REST equivalents, and the token counts come from
`node -e "require('@anthropic-ai/tokenizer').countTokens(...)"`.
