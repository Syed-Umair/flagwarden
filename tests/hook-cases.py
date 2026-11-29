import json, subprocess, os, sys
P="${PROD:?prod env key}"; D="${DEV:?dev env key}"
R5='\'{"type":"ALL","rules":[{"type":"ANY","conditions":[{"operator":"PERCENTAGE_SPLIT","property":"$.identity.key","value":"5"}]}]}\''
exp_body = '{"feature":10,"name":"checkout_cta","hypothesis":"h","metrics":[{"metric":2,"expected_direction":"increase"}],\n "experiment_rollout":{"enabled":false,"rollout_percentage":100,"feature_state_value":{"type":"string","value":"control"},\n "multivariate_feature_state_values":[{"multivariate_feature_option":6,"percentage_allocation":50}]}}'
X=f'api/v1/environments/{P}'
cases = [
 # read-only (none)
 ("none", "flagsmith flag list --no-input --jq '.[]|\"\\(.feature) \\(.enabled) \\(.value)\"'"),
 ("none", "flagsmith flag list --no-input -e production --jq '.[]|\"\\(.feature) \\(.enabled) \\(.value)\"'"),
 ("none", "flagsmith env list --jq '.[]|\"\\(.name) \\(.api_key)\"'"),
 ("none", "flagsmith flag get new_checkout -e production --jq '{enabled,value,segment_overrides}'"),
 ("none", "flagsmith segment list --jq '.[]|select(.name==\"rollout-new_checkout\")|.id'"),
 ("none", "for i in $(seq 100); do flagsmith eval new_checkout --identity probe-$i -e production --jq .enabled; done | grep -c true"),
 ("none", "git grep -nE \"hasFeature|isFeatureEnabled|getValue|get_flag|is_feature_enabled|useFlags\" -- src/"),
 ("none", "flagsmith flag list -e production --jq '.[]|select(.enabled or .segment_overrides>0)|\"\\(.feature) on=\\(.enabled) ovr=\\(.segment_overrides)\"'"),
 ("none", "flagsmith api api/v1/projects/$FLAGSMITH_PROJECT/audit/ --jq '.results[:10][]|\"\\(.created_date) \\(.log)\"'"),
 ("none", "flagsmith flag list --feature dark_mode -e production --jq '.[]|select(.enabled)|.segment.name'"),
 ("none", "flagsmith eval dark_mode -e production --identity user-42 --jq .enabled"),
 ("none", "flagsmith flag list --feature dark_mode --identities -e production"),
 ("none", f"for k in {D} {P}; do flagsmith flag list -e $k --jq '.[]|select(.segment_overrides+.identity_overrides==0)|\"\\(.feature) \\(.enabled)\"'; done | sort | uniq -c | awk -v n=2 '$1==n{{$1=\"\";print}}'"),
 ("none", "flagsmith api \"api/v1/projects/$FLAGSMITH_PROJECT/features/?page_size=100\" --jq '.results[]|select(.created_date < (now-90*86400|todate))|.name'"),
 ("none", "git fetch && git grep -c \"legacy_banner\" origin/main"),
 ("none", "gh pr view 12 --json state --jq .state"),
 ("none", f"flagsmith api {X}/experiments/ --jq .count"),
 ("none", "flagsmith feature variant list checkout_cta --jq '.[]|\"\\(.id) \\(.key)\"'"),
 ("none", f"flagsmith api {X}/experiments/2/results/refresh/ -X POST"),
 ("none", f"flagsmith api {X}/experiments/2/results/ --jq '.results|{{as_of,err:.last_error_at}}'"),
 # flag-write previews without --yes (CLI refuses): none
 ("none", "flagsmith flag update new_checkout --segment rollout-new_checkout --enable -e production 2>&1 | head -1"),
 # writes (ask)
 ("ask", f"flagsmith segment create rollout-new_checkout --rules {R5} --yes --jq .id"),
 ("ask", f"flagsmith segment create rollout-new_checkout --rules {R5}"),
 ("ask", "flagsmith flag update new_checkout --segment rollout-new_checkout --enable -e production --yes --jq .enabled"),
 ("ask", f"flagsmith segment update rollout-new_checkout --rules {R5.replace('\"5\"','\"25\"')} --yes --jq .id"),
 ("ask", "flagsmith flag enable new_checkout -e production --yes --jq .enabled"),
 ("ask", "flagsmith flag delete new_checkout --segment rollout-new_checkout -e production --yes"),
 ("ask", "flagsmith segment delete rollout-new_checkout --yes"),
 ("ask", "flagsmith flag disable new_checkout --segment rollout-new_checkout -e production --yes --jq .enabled"),
 ("ask", "flagsmith flag disable new_checkout -e production --yes --jq .enabled"),
 ("ask", f"flagsmith flag disable dark_mode -e {P} --yes --jq .enabled"),
 ("ask", "flagsmith flag disable dark_mode --segment beta-users -e production --yes --jq .enabled"),
 ("ask", "flagsmith flag enable dark_mode -e production --yes --jq .enabled"),
 ("ask", "git switch -c flagwarden/cleanup-2026-11-29 && git commit -qam x && flagsmith feature update legacy_banner --archive --yes --jq .id"),
 ("ask", "flagsmith feature update legacy_banner --archive --yes --jq .id"),
 ("ask", "flagsmith feature update legacy_banner --unarchive --yes"),
 ("ask", "flagsmith feature delete legacy_banner --yes"),
 ("ask", "flagsmith feature create legacy_banner --value x --enabled --yes"),
 ("ask", 'flagsmith feature create checkout_cta --value control --enabled --description "Treatment CTA raises checkout" --yes --jq .id'),
 ("ask", "flagsmith feature variant add checkout_cta --value treatment --key treatment --weight 50 --yes"),
 ("ask", f"echo '{{\"name\":\"checkout_completed\",\"aggregation\":\"occurrence\",\"direction\":\"up\",\"definition\":{{\"version\":1,\"event\":\"checkout_completed\"}}}}' | flagsmith api {X}/experiment-metrics/ -X POST --input - --jq .id"),
 ("ask", f"echo '{exp_body}' | flagsmith api {X}/experiments/ -X POST --input - --jq '{{id,status}}'"),
 ("ask", f"flagsmith api {X}/experiments/2/start/ -X POST --jq .status"),
 ("ask", f"flagsmith api {X}/experiments/2/pause/ -X POST --jq .status"),
 ("ask", f"flagsmith api {X}/experiments/2/complete/ -X POST -f rollout_decision=variant -F rollout_variant=6 --jq '{{status,rollout_decision}}'"),
 ("ask", "FLAGSMITH_API_KEY_localhost_8000=abcd1234.SECRETSECRET flagsmith flag enable dark_mode -e production --yes"),
]
guard=sys.argv[1]; cwd=sys.argv[2]
env=dict(os.environ); env.pop('FLAGWARDEN_SAFE_ENVS',None)
fails=0
for i,(want,cmd) in enumerate(cases):
    for mode in ('pre','post'):
        ev='PreToolUse' if mode=='pre' else 'PostToolUse'
        j={"session_id":"abc123","transcript_path":"/root/.claude/projects/x/t.jsonl","cwd":cwd,"permission_mode":"default",
           "hook_event_name":ev,"tool_name":"Bash","tool_input":{"command":cmd,"description":"run","timeout":120000,"run_in_background":False},
           "tool_use_id":f"toolu_{i}"}
        if mode=='post': j["tool_response"]={"stdout":"","stderr":"","interrupted":False}
        r=subprocess.run([guard,mode],input=json.dumps(j),capture_output=True,text=True,env=env)
        if r.returncode!=0: print("RC",r.returncode,cmd); fails+=1
        out=r.stdout.strip()
        if mode=='pre':
            got='none' if not out else json.loads(out)['hookSpecificOutput']['permissionDecision']
            ok= got==want
            print(f"{'ok ' if ok else 'BAD'} want={want:4} got={got:4} :: {cmd[:110]!r}" + ("" if not out else "\n      reason: "+json.loads(out)['hookSpecificOutput']['permissionDecisionReason']))
            if not ok: fails+=1
        elif out: print("POST emitted output!", out); fails+=1
print("FAILS", fails, "of", len(cases))
