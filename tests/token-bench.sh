#!/usr/bin/env bash
# Re-run every skill with the FINAL SKILL.md commands; log lean output and raw equivalents.
# Reference harness used for docs/token-report.md. Runs every skill flow with the final SKILL.md
# commands (L), the same reads as CLI --json (C) and as raw REST (R), and logs each to $OUT/<skill>.{lean,cli,rest}.
# Count tokens with: npx @anthropic-ai/tokenizer or tools/token-count.sh-style counting. Needs a seeded instance
# (scripts/seed.sh) and a small demo app repo; the experiment step cherry-picks a commit from that repo.
. "${FW_ENV:?set FW_ENV to a file exporting FLAGSMITH_* vars, DEV and PROD env keys}"
O="${OUT:-./token-bench-out}"; rm -rf $O; mkdir -p $O
cd "${DEMO_APP:?set DEMO_APP to the demo app git repo}"
H="Authorization: Api-Key $FLAGSMITH_API_KEY"; B=http://localhost:8000/api/v1
rest() { curl -s -H "$H" "$B$1"; echo; }
sdk() { curl -s -H "X-Environment-Key: $1" "$B$2"; echo; }
# L <skill> <lean cmd> ; C <skill> <cli-json raw cmd> ; R <skill> <rest raw cmd>
L() { echo "\$ $2"; out="$(bash -c "$2" 2>&1)"; printf '%s\n' "$out"; printf '%s\n' "$out" >> $O/$1.lean; }
C() { bash -c "$2" >> $O/$1.cli 2>&1; }
R() { bash -c "$2" >> $O/$1.rest 2>&1; }
export -f rest sdk; export H B
P=$PROD; D=$DEV
FL_REST="rest '/environments/\$K/featurestates/?page_size=200'; rest '/projects/1/features/?page_size=100'"
RJ() { echo "'{\"type\":\"ALL\",\"rules\":[{\"type\":\"ANY\",\"conditions\":[{\"operator\":\"PERCENTAGE_SPLIT\",\"property\":\"\$.identity.key\",\"value\":\"$1\"}]}]}'"; }
PROBE='for i in $(seq 100); do flagsmith eval F --identity probe-$i -e production --jq .enabled; done | grep -c true'
PROBE_CLI='for i in $(seq 100); do flagsmith eval F --identity probe-$i -e production --json; done'
PROBE_REST="for i in \$(seq 100); do sdk $P \"/identities/?identifier=probe-\$i\"; done"

echo "=================== /flags"
for e in "" "-e production"; do
L flags "flagsmith flag list --no-input $e --jq '.[]|\"\(.feature) \(.enabled) \(.value) \(.segment_overrides+.identity_overrides)\"'"
C flags "flagsmith flag list $e --json"
K=$([[ -z $e ]] && echo $D || echo $P); R flags "K=$K; $FL_REST"
done

echo "=================== rollout"
S=rollout; F=new_checkout
L $S "flagsmith env list --jq '.[]|\"\(.name) \(.api_key)\"'"; C $S "flagsmith env list --json"; R $S "rest '/environments/?project=1'"
L $S "flagsmith flag get $F -e production --jq '{enabled,value,segment_overrides}'"; C $S "flagsmith flag get $F -e production --json"; R $S "rest '/projects/1/features/?environment=2&search=$F'"
L $S "flagsmith segment list --jq '.[]|select(.name==\"rollout-$F\")|.id'"; C $S "flagsmith segment list --json"; R $S "rest '/projects/1/segments/?page_size=100'"
echo "## APPROVAL 1: plan + 5%"
L $S "flagsmith segment create rollout-$F --rules $(RJ 5) --yes --jq .id"
C $S "flagsmith segment get rollout-$F"; R $S "rest '/projects/1/segments/?q=rollout-$F'"
L $S "flagsmith flag update $F --segment rollout-$F --enable -e production --yes --jq .enabled"
C $S "flagsmith flag get $F -e production"; R $S "rest '/environments/$P/featurestates/?feature=1'"
for pct in 5 25 50; do
  if [[ $pct != 5 ]]; then echo "## APPROVAL stage $pct"
    L $S "flagsmith segment update rollout-$F --rules $(RJ $pct) --yes --jq .id"; C $S "flagsmith segment get rollout-$F"; R $S "rest '/projects/1/segments/?q=rollout-$F'"; fi
  L $S "${PROBE//F/$F}"; C $S "${PROBE_CLI//F/$F}"; R $S "$PROBE_REST"
  echo "VERIFY api pct=$(curl -s -H "$H" "$B/projects/1/segments/?q=rollout-$F" | jq -r '.results[0].rules[0].rules[0].conditions[0].value') override=$(flagsmith flag list --feature $F -e production --jq '.[0].enabled')"
done
echo "## APPROVAL 100%"
L $S "flagsmith flag enable $F -e production --yes --jq .enabled"; C $S "flagsmith flag get $F -e production"; R $S "rest '/environments/$P/featurestates/?feature=1'"
L $S "flagsmith flag delete $F --segment rollout-$F -e production --yes"
L $S "flagsmith segment delete rollout-$F --yes"
L $S "${PROBE//F/$F}"; C $S "${PROBE_CLI//F/$F}"; R $S "$PROBE_REST"
echo "## ROLLBACK (approval)"
L $S "flagsmith flag disable $F -e production --yes --jq .enabled"; C $S "flagsmith flag get $F -e production"; R $S "rest '/environments/$P/featurestates/?feature=1'"
L $S "${PROBE//F/$F}"; C $S "${PROBE_CLI//F/$F}"; R $S "$PROBE_REST"
echo "VERIFY final: $(flagsmith flag get $F -e production --jq '{enabled,segment_overrides}') segments=$(flagsmith segment list --jq length)"

echo "=================== kill-switch"
S=kill; F=dark_mode
echo "## SETUP incident precondition (not part of skill)"
flagsmith flag enable dark_mode -e production --yes --jq .enabled
flagsmith segment create beta-users --rules '{"type":"ALL","rules":[{"type":"ANY","conditions":[{"operator":"EQUAL","property":"plan","value":"beta"}]}]}' --yes --jq .id
flagsmith flag update dark_mode --segment beta-users --enable -e production --yes --jq .enabled
L $S "flagsmith env list --jq '.[]|\"\(.name) \(.api_key)\"'"; C $S "flagsmith env list --json"; R $S "rest '/environments/?project=1'"
L $S "git grep -nE \"hasFeature|isFeatureEnabled|getValue|get_flag|is_feature_enabled|useFlags\" -- src/"
C $S "git grep -nE \"hasFeature|isFeatureEnabled|getValue|get_flag|is_feature_enabled|useFlags\" -- src/"; R $S "git grep -nE \"hasFeature|isFeatureEnabled|getValue|get_flag|is_feature_enabled|useFlags\" -- src/"
L $S "flagsmith flag list -e production --jq '.[]|select(.enabled or .segment_overrides>0)|\"\(.feature) on=\(.enabled) ovr=\(.segment_overrides)\"'"
C $S "flagsmith flag list -e production --json"; R $S "K=$P; $FL_REST"
L $S "flagsmith api api/v1/projects/\$FLAGSMITH_PROJECT/audit/ --jq '.results[:10][]|\"\(.created_date) \(.log)\"'"
C $S "flagsmith api api/v1/projects/1/audit/"; R $S "rest /projects/1/audit/"
L $S "flagsmith flag list --feature $F -e production --jq '.[]|select(.enabled)|.segment.name'"
C $S "flagsmith flag list --feature $F -e production --json"; R $S "rest '/features/feature-segments/?environment=2&feature=2'; rest '/features/featurestates/?environment=2&feature=2'"
echo "## APPROVAL (one)"
L $S "flagsmith flag disable $F -e production --yes --jq .enabled"; C $S "flagsmith flag get $F -e production"; R $S "rest '/environments/$P/featurestates/?feature=2'"
L $S "flagsmith flag disable $F --segment beta-users -e production --yes --jq .enabled"
L $S "flagsmith eval $F -e production --jq .enabled"; C $S "flagsmith eval $F -e production --json"; R $S "sdk $P /flags/"
L $S "flagsmith eval $F -e production --identity user-42 --jq .enabled"; C $S "flagsmith eval $F -e production --identity user-42 --json"; R $S "sdk $P '/identities/?identifier=user-42'"
L $S "flagsmith eval $F -e production --identity probe --trait plan=beta --jq .enabled"; C $S "flagsmith eval $F -e production --identity probe --trait plan=beta --json"; R $S "sdk $P '/identities/?identifier=probe'"
echo "## RESTORE (human asks)"
L $S "flagsmith flag enable $F -e production --yes --jq .enabled"
L $S "flagsmith flag enable $F --segment beta-users -e production --yes --jq .enabled"
echo "VERIFY restored: default=$(flagsmith eval $F -e production --jq .enabled) beta=$(flagsmith eval $F -e production --identity b1 --trait plan=beta --jq .enabled)"

echo "=================== cleanup"
S=cleanup; F=legacy_banner
L $S "flagsmith env list --jq '.[]|\"\(.name) \(.api_key)\"'"; C $S "flagsmith env list --json"; R $S "rest '/environments/?project=1'"
L $S "for k in $D $P; do flagsmith flag list -e \$k --jq '.[]|select(.segment_overrides+.identity_overrides==0)|\"\(.feature) \(.enabled) \(.value) \(.lifecycle_stage)\"'; done | sort | uniq -c | awk -v n=2 '\$1==n{\$1=\"\";print}'"
C $S "flagsmith flag list -e $D --json; flagsmith flag list -e $P --json"; R $S "K=$D; $FL_REST; K=$P; $FL_REST"
L $S "flagsmith api \"api/v1/projects/\$FLAGSMITH_PROJECT/features/?page_size=100\" --jq '.results[]|select(.created_date<(now-90*86400|todate))|.name'"
C $S "flagsmith api 'api/v1/projects/1/features/?page_size=100'"; R $S "rest '/projects/1/features/?page_size=100'"
L $S "git grep -n \"$F\"; git grep -n legacyBanner"; C $S "git grep -n \"$F\""; R $S "git grep -n \"$F\""
echo "## code change: cherry-pick the earlier hand edit (ON path kept, tests updated)"
git switch -qc flagwarden/cleanup-2026-11-29 && git cherry-pick -n f444e3b >/dev/null && npm test 2>&1 | grep -E '^# (pass|fail)'
echo "## APPROVAL 1 (PR)"
L $S "git commit -qam 'Remove legacy_banner flag (served ON everywhere)' && git diff --stat HEAD~1"
L $S "gh pr create --fill 2>&1 | head -1"
echo "## SIMULATED merge (no remote): merge into main"
git switch -q main && git merge -q --no-ff flagwarden/cleanup-2026-11-29 -m "Merge cleanup PR"
L $S "git grep -c \"$F\" main; echo rc=\$?"
echo "## APPROVAL 2 (retire)"
L $S "flagsmith feature update $F --archive --yes --jq .id"; C $S "flagsmith feature get $F"; R $S "rest '/projects/1/features/?search=$F'"
L $S "flagsmith feature delete $F --yes"
echo "VERIFY gone: $(flagsmith feature get $F 2>&1 | head -1)"

echo "=================== experiment"
S=experiment; F=checkout_cta; X="api/v1/environments/$P"
L $S "flagsmith env list --jq '.[]|\"\(.name) \(.api_key)\"'"; C $S "flagsmith env list --json"; R $S "rest '/environments/?project=1'"
L $S "flagsmith api $X/experiments/ --jq .count"; C $S "flagsmith api $X/experiments/"; R $S "rest /environments/$P/experiments/"
echo "## APPROVAL A (flag)"
L $S "flagsmith feature create $F --value control --enabled --description \"Treatment CTA raises the checkout_completed rate\" --yes --jq .id"
C $S "flagsmith feature get $F"; R $S "rest '/projects/1/features/?search=$F'"
FID=$(flagsmith feature get $F --jq .id)
L $S "flagsmith feature variant add $F --value treatment --key treatment --weight 50 --yes"
VID=$(flagsmith feature variant list $F --jq '.[0].id')
echo "FID=$FID VID=$VID"
echo "## code: cherry-pick earlier experiment change; simulated PR merge + deploy"
git cherry-pick -n 284bf3d >/dev/null && git commit -qam "checkout_cta experiment" && npm test 2>&1 | grep -E '^# (pass|fail)'
echo "## APPROVAL B (metric + experiment)"
L $S "echo '{\"name\":\"checkout_completed\",\"aggregation\":\"occurrence\",\"direction\":\"up\",\"definition\":{\"version\":1,\"event\":\"checkout_completed\"}}' | flagsmith api $X/experiment-metrics/ -X POST --input - --jq .id"
MID=$(flagsmith api $X/experiment-metrics/ --jq '.results[0].id')
C $S "flagsmith api $X/experiment-metrics/$MID/"; R $S "rest /environments/$P/experiment-metrics/$MID/"
L $S "echo '{\"feature\":$FID,\"name\":\"$F\",\"hypothesis\":\"Treatment CTA raises checkout_completed\",\"metrics\":[{\"metric\":$MID,\"expected_direction\":\"increase\"}],
 \"experiment_rollout\":{\"enabled\":false,\"rollout_percentage\":100,\"feature_state_value\":{\"type\":\"string\",\"value\":\"control\"},
 \"multivariate_feature_state_values\":[{\"multivariate_feature_option\":$VID,\"percentage_allocation\":50}]}}' | flagsmith api $X/experiments/ -X POST --input - --jq '{id,status}'"
EID=$(flagsmith api $X/experiments/ --jq '.results[0].id')
C $S "flagsmith api $X/experiments/$EID/"; R $S "rest /environments/$P/experiments/$EID/"
echo "## APPROVAL C (start)"
L $S "flagsmith api $X/experiments/$EID/start/ -X POST --jq .status"; C $S "flagsmith api $X/experiments/$EID/"; R $S "rest /environments/$P/experiments/$EID/"
echo "VERIFY split: $(for i in $(seq 100); do flagsmith eval $F --identity probe-$i -e production --jq .value; done | sort | uniq -c | tr '\n' ' ')"
L $S "flagsmith api $X/experiments/$EID/results/refresh/ -X POST"
L $S "flagsmith api $X/experiments/$EID/results/ --jq '.results|{as_of,err:.last_error_at,srm:.payload.srm_p_value,m:[.payload.metrics[]?|{metric_id,inference}]}'"
C $S "flagsmith api $X/experiments/$EID/results/; flagsmith api $X/experiments/$EID/"; R $S "rest /environments/$P/experiments/$EID/results/; rest /environments/$P/experiments/$EID/"
echo "## APPROVAL D (complete with winner=variant; human override since results null)"
L $S "flagsmith api $X/experiments/$EID/complete/ -X POST -f rollout_decision=variant -F rollout_variant=$VID --jq '{status,rollout_decision}'"
C $S "flagsmith api $X/experiments/$EID/"; R $S "rest /environments/$P/experiments/$EID/"
echo "VERIFY winner: $(for i in $(seq 100); do flagsmith eval $F --identity probe-$i -e production --jq .value; done | sort | uniq -c | tr '\n' ' ')"
