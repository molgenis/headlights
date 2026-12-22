#!/bin/sh
# Queries spot and checks the exact answers of the molgenis site. The Blaze sites
# don't know genomic_variant and fail those queries, which doesn't matter here.
#
#   counts-test.sh <spot url>    needs curl and jq
set -eu

spot=$1
failed=0

leaf() {
  jq -cn --arg key "$1" --arg value "$2" \
    '{operand: "OR", children: [{key: $key, type: "EQUALS", system: "", value: $value}]}'
}

# check <name> <criteria, comma separated> <what the answer must contain>
check() {
  id=$(cat /proc/sys/kernel/random/uuid 2> /dev/null || uuidgen)
  query=$(jq -cnr --arg id "$id" --argjson criteria "[$2]" '
    {ast: {operand: "OR", children: (if $criteria == [] then [] else [{operand: "AND", children: $criteria}] end)}, id: $id}
    | {lang: "ast", payload: (tojson | @base64)} | tojson | @base64')
  curl -sfS -m 10 -H 'Content-Type: application/json' \
    -d "$(jq -cn --arg query "$query" --arg id "$id" '{query: $query, id: $id}')" "$spot/beam"
  answer=$(curl -sS -N -m 60 "$spot/beam/$id" | sed -n 's/^data: //p' |
    jq -c 'select(.from == "focus.molgenis.broker" and .status != "claimed")')
  if printf '%s' "$answer" | jq -e --argjson expected "$3" \
    '.status == "succeeded" and (.body | @base64d | fromjson | contains($expected))' > /dev/null 2>&1; then
    echo "  ok    $1"
  else
    got=$(printf '%s' "$answer" | jq -c '{status, body: ((.body | @base64d | fromjson | {totals, stratifiers})? // .body)}')
    echo "  FAIL  $1: expected $3, got ${got:-no answer}"
    failed=1
  fi
}

diagnosis=$(leaf diagnosis C50)
variant=$(leaf genomic_variant chr13:32340300:GT:G)

check "all patients" "" \
  '{"totals": {"patient": 23, "specimen": 38}, "stratifiers": {"gender": {"male": 12, "female": 8, "other": 2, "unknown": 1}}}'
check "diagnosis C50" "$diagnosis" '{"totals": {"patient": 2}}'
check "variant chr13:32340300:GT:G" "$variant" '{"totals": {"patient": 2}}'
check "variant and diagnosis" "$variant,$diagnosis" '{"totals": {"patient": 1}}'

exit $failed
