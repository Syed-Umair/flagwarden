# @flagsmith/cli v2: verified against self-hosted Flagsmith

I ran every command below on 2026-11-29 with `flagsmith version v2.0.0` (npm `@flagsmith/cli`)
against a local Flagsmith API built from source: `main@91eb6f7`, which is release-manifest
2.295.2 and above the 2.263.0 minimum the CLI needs for writes. The instance came from
`scripts/selfhost.sh` (source mode) with demo data from `scripts/seed.sh`.
Outputs are trimmed to what an agent needs.

## Setup and quirks

```bash
npm i -g @flagsmith/cli
eval "$(scripts/seed.sh | grep ^export)"   # sets all of the variables below
export FLAGSMITH_API_URL=http://localhost:8000          # bare base URL, NO /api/v1
export FLAGSMITH_API_KEY_localhost_8000=<org API key>   # host-scoped, see quirk 1
export FLAGSMITH_PROJECT=1                              # id or name
export FLAGSMITH_ENVIRONMENT=<client env key>           # e.g. development's key
export FLAGSMITH_NO_INPUT=1
```

1. **The key variable name depends on the host for self-hosted instances.** With a non-default
   `FLAGSMITH_API_URL`, plain `FLAGSMITH_API_KEY` is ignored. Without a keychain you get
   `Error: OS keychain unavailable ... Set FLAGSMITH_API_KEY_localhost_8000`. To build the
   name, append the host and port, writing `-` as `--` and `.` or `:` as `_`. For example,
   `flagsmith-staging.com:8000` becomes `FLAGSMITH_API_KEY_flagsmith__staging_com_8000`.
   Plain `FLAGSMITH_API_KEY` only applies to the default host, api.flagsmith.com.
2. **Key type.** An Organisation ("Master") API key created with `is_admin:true` works for
   everything, experiments included. `flagsmith auth status` shows
   `Identity  Master API key` and `Credential source  $FLAGSMITH_API_KEY_localhost_8000`.
   On the raw REST API the header is `Authorization: Api-Key <key>`. `Token <key>` returns
   401; `Token` is only for user session tokens from `/auth/login/`.
3. **The npm shim drops exit codes.** `index.js` calls `child_process.spawn` and never
   forwards the child's exit status, so **every failure exits 0** when you run the npm
   `flagsmith`. That includes "not found", "pass --yes", HTTP 500 and `eval --test` on a
   disabled flag. The native Go binary behaves correctly: 1 for errors, 2 for a missing
   confirmation. Use the native binary:
   ```bash
   ln -sf "$(npm root -g)/@flagsmith/cli/node_modules/@flagsmith/cli_linux_amd64/flagsmith" ~/.local/bin/flagsmith
   ```
   On macOS use `cli_darwin_arm64` or `cli_darwin_amd64`. Alternatively, check stderr for `^Error:`.
4. **Only some writes need `--yes` when there is no TTY.** `flag update|enable|disable|delete`,
   `feature delete` and `segment delete` refuse with
   `Error: pass --yes to confirm "Update dark_mode in environment development (...)?"`
   followed by the full usage text (about 25 lines). The native binary exits 2 and nothing
   changes, which makes a dry-run style preview. **`segment create|update`, `feature create|update`
   and `feature variant add` run immediately without `--yes`** (re-verified 2026-11-29), so the
   guard hook asks for them with or without `--yes`.
5. **The `✓ ...` confirmation line goes to stderr.** stdout carries only the data, so
   `--jq` output stays clean.
6. **PERCENTAGE_SPLIT rules must include a `property`.** If it is omitted, null or `""`,
   `segment create/update` returns **HTTP 500**: the server's `segments/serializers.py`
   does `condition["property"]`, and the CLI drops empty properties. The same bug is in
   v2.295.2. Use `"property":"$.identity.key"`, which gives a correct split: 49 of 100
   identities matched at 50%. The raw REST API also accepts `"property":null`.
7. **`--rules` takes one root rule object, not an array.** Passing `[...]` fails with
   `cannot unmarshal array into Go value of type api.SegmentRule`.
8. **`LIFECYCLE` is not based on age.** `legacy_banner` was backdated 120 days and still
   shows `new`. To find stale flags, use `scripts/fs stale <env> [days]` or the `updated_at` field.
9. **`feature variant add` without `--weight` returns HTTP 500.** Pass `--weight 0..100`.
10. **Segment names are not unique.** A second `segment create rollout-x` succeeds, and then
    `segment update rollout-x` fails with `is ambiguous (2 matches) — use its id instead`.
11. **`-e` also accepts the environment name** (`-e production`) for reads, writes and `eval`.
12. **`api/v1/projects/<id>/audit/` returns `count:0` on this unlicensed self-hosted instance**
    even though `audit_auditlog` has rows: the audit log is plan-gated.

## Reads

```console
$ flagsmith environment list
NAME          KEY                      DESCRIPTION
development   <dev-env-key>
production    <prod-env-key>

$ flagsmith flag list
NAME                    TYPE           STATE   VALUE            LIFECYCLE
new_checkout            standard       off     -                new
dark_mode               standard       on      -                new
pricing_page_headline   multivariate   on      Simple pricing   new

$ flagsmith flag list --jq '.[] | "\(.feature)\t\(.enabled)\t\(.value)"'
new_checkout	false	null
dark_mode	true	null
# JSON fields per flag: feature,type,description,enabled,value,segment_overrides,
#   identity_overrides,code_references,lifecycle_stage (+variants for multivariate)

$ flagsmith flag get banner_text --jq '{feature,enabled,value}'
{"enabled":true,"feature":"banner_text","value":"Welcome!"}

$ flagsmith flag get nonexistent_flag            # native rc=1
Error: feature "nonexistent_flag" not found in development (<dev-env-key>)

$ flagsmith flag list --feature dark_mode         # segment overrides, in priority order
PRIORITY   SEGMENT                 STATE   VALUE
0          rollout-dark_mode (2)   on      -

$ flagsmith segment list
NAME                   ID   CONDITIONS   DESCRIPTION
rollout-new_checkout   1    1
$ flagsmith segment get rollout-dark_mode --jq '.rules.rules[0].conditions[0]'
{"operator":"PERCENTAGE_SPLIT","property":"$.identity.key","value":"50"}
```

Use `-e <other env key or name>` to target production, for example `flagsmith -e production flag list`.

## Toggle and value (environment default)

```console
$ flagsmith flag enable legacy_search --yes
✓ Enabled legacy_search in environment development (<dev-env-key>)    # stderr
$ flagsmith flag disable dark_mode --yes
✓ Disabled dark_mode in environment development (<dev-env-key>)
$ flagsmith flag update banner_text --value "Welcome!" --yes --jq '{feature,enabled,value}'
✓ Set banner_text to "Welcome!" in environment development (<dev-env-key>)
{"enabled":true,"feature":"banner_text","value":"Welcome!"}
# also: --type integer|boolean|string to force the value type
```

## Percentage rollout (segment and override)

```console
$ cat rollout.json
{"type":"ALL","rules":[{"type":"ANY","conditions":[{"operator":"PERCENTAGE_SPLIT","property":"$.identity.key","value":"10"}]}]}
$ flagsmith segment create rollout-dark_mode --rules @rollout.json --yes
✓ Created segment rollout-dark_mode (2)
$ flagsmith flag update dark_mode --segment rollout-dark_mode --enable --yes
✓ Enabled dark_mode for segment rollout-dark_mode (2) in environment development (...)
# change the percentage: --rules replaces the whole tree (segment rules are project-wide)
$ flagsmith segment update rollout-dark_mode --yes --rules \
  '{"type":"ALL","rules":[{"type":"ANY","conditions":[{"operator":"PERCENTAGE_SPLIT","property":"$.identity.key","value":"50"}]}]}'
✓ Updated segment rollout-dark_mode (2)
# rollback / remove the override in this env:
$ flagsmith flag delete dark_mode --segment rollout-dark_mode --yes
✓ Deleted dark_mode override for segment rollout-dark_mode (2) in environment development (...)
```

`flag delete` only removes a **segment override**. To delete a whole feature, use `feature delete`.

## Features and multivariate

```console
$ flagsmith feature create pricing_page_headline --value "Simple pricing" --description "headline copy test" --yes
✓ Created feature pricing_page_headline (5)
$ flagsmith feature variant add pricing_page_headline --key bold --value "Pricing that scales" --weight 30 --yes
✓ Added variant Pricing that scales (1) to pricing_page_headline
$ flagsmith feature variant list pricing_page_headline
VALUE                 WEIGHT   KEY     ID
Pricing that scales   30%      bold    1
Plans and pricing     20%      plain   2
$ flagsmith flag update pricing_page_headline --weight bold=50,plain=50 --yes    # per-env weights
✓ Set pricing_page_headline weights to bold=50, plain=50 in environment development (...)
$ flagsmith feature delete temp_flag --yes
✓ Deleted feature temp_flag (6)
```

## Evaluate (uses the SDK API with FLAGSMITH_ENVIRONMENT; no extra key needed)

```console
$ flagsmith evaluate
FEATURE         ENABLED   VALUE      REASON
dark_mode       off       -          STATIC
banner_text     on        Welcome!   STATIC
$ flagsmith eval dark_mode --identity user-1 --json
{"name":"dark_mode","enabled":true,"value":null,"reason":"TARGETING_MATCH; segment=rollout-dark_mode"}
$ flagsmith eval --identity u7 --jq '.flags.dark_mode.enabled'   # all flags: {"flags":{<name>:{...}}}
$ flagsmith eval pricing_page_headline --identity u7 --jq .value
Pricing that scales
$ flagsmith eval new_pipeline --test && ./deploy.sh   # gate; needs the native binary (quirk 3)
```

## Experiments through `flagsmith api` (server needs `EXPERIMENTATION_ENABLED=true`)

`/version/` shows `experimentation_enabled`. When it is off, these endpoints return 403.
Experiments can only be created on **multivariate** features. Results and exposures stay
`null` unless a warehouse is configured. On self-hosted, that means ClickHouse or Snowflake.

```console
$ E=$FLAGSMITH_ENVIRONMENT
$ flagsmith api api/v1/environments/$E/experiments/
{"count":0,"next":null,"previous":null,"results":[],"status_counts":{"created":0,"running":0,"paused":0,"completed":0}}
$ echo '{"name":"checkout_conversion","aggregation":"occurrence","direction":"up","definition":{"version":1,"event":"checkout_completed"}}' \
  | flagsmith api api/v1/environments/$E/experiment-metrics/ -X POST --input -
{"id":1,"name":"checkout_conversion","aggregation":"occurrence","direction":"up",...}
#   aggregation: count|sum|mean|occurrence   direction: up|down|informational
$ cat exp.json
{"feature":5,"name":"headline_test","hypothesis":"Bolder headline lifts checkout",
 "metrics":[{"metric":1,"expected_direction":"increase"}],
 "experiment_rollout":{"enabled":true,"rollout_percentage":100,
   "feature_state_value":{"type":"string","value":"Simple pricing"},
   "multivariate_feature_state_values":[{"multivariate_feature_option":1,"percentage_allocation":50},
                                        {"multivariate_feature_option":2,"percentage_allocation":50}]}}
$ flagsmith api api/v1/environments/$E/experiments/ -X POST --input exp.json
{"id":1,"feature":5,"name":"headline_test","status":"created",...}
$ flagsmith api api/v1/environments/$E/experiments/1/start/ -X POST --jq '{id,status}'
{"id":1,"status":"running"}
$ flagsmith api api/v1/environments/$E/experiments/1/pause/ -X POST --jq .status
paused
$ flagsmith api api/v1/environments/$E/experiments/1/complete/ -F rollout_decision=control --jq '{status,rollout_decision}'
{"rollout_decision":"control","status":"completed"}     # control|variant(+rollout_variant)|disable; required
$ flagsmith api api/v1/environments/$E/experiments/1/results/      -> {"results":null}
$ flagsmith api api/v1/environments/$E/experiments/1/exposures/    -> {"exposures":null}
# also: PATCH .../experiments/<id>/rollout/ (experiment_rollout body), POST .../results/refresh/
```

`flagsmith api` paths are relative to the base URL. Include the `api/v1/` prefix.
`-F k=v` implies POST.
