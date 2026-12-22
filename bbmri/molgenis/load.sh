#!/bin/sh
# Fills a MOLGENIS EMX2 with the demo data of its beta patient registry, in the
# schema `molgenis`, and lets anonymous count in it, unless that is done already.
#
#   load.sh <emx2 url> <admin password>    needs curl and jq
set -eu

emx2=$1
password=$2
session=$(mktemp)

# graphql <path> <query>: prints the answer's data, or fails with its errors
graphql() {
  answer=$(jq -cn --arg query "$2" '{query: $query}' |
    curl -sS -b "$session" -c "$session" -H 'Content-Type: application/json' -d @- "$emx2$1/api/graphql")
  if ! printf '%s' "$answer" | jq -ce 'if .errors or ([.data[]? | objects | .status] | index("FAILED")) then empty else .data end'; then
    printf '%s\n' "$answer" >&2
    return 1
  fi
}

until curl -sf -o /dev/null "$emx2/api/graphql?query=%7B_session%7Bemail%7D%7D"; do sleep 2; done

graphql "" "mutation { signin(email: \"admin\", password: \"$password\") { status message } }" > /dev/null

schemas=$(graphql "" '{ _schemas { id } }')
if printf '%s' "$schemas" | jq -e 'any(._schemas[]; .id == "molgenis")' > /dev/null; then
  members=$(graphql /molgenis '{ _schema { members { email role } } }')
  # Count is granted last, so without it an earlier run was interrupted
  if printf '%s' "$members" | jq -e 'any(._schema.members[]?; .email == "anonymous" and .role == "Count")' > /dev/null; then
    echo "Test data already loaded"
    exit 0
  fi
  graphql "" 'mutation { deleteSchema(id: "molgenis") { status message } }' > /dev/null
fi

created=$(graphql "" 'mutation { createSchema(name: "molgenis", template: "PATIENT_REGISTRY_BETA", includeDemoData: true) { status message taskId } }')
task=$(printf '%s' "$created" | jq -r .createSchema.taskId)
while :; do
  status=$(curl -sfS --retry 3 -b "$session" "$emx2/api/tasks/$task" | jq -r .status)
  case $status in
    COMPLETED) break ;;
    WAITING | RUNNING) sleep 2 ;;
    *)
      echo "Loading the test data ended with status $status" >&2
      exit 1
      ;;
  esac
done

# Counting by diagnosis reads the terms in this schema as the caller
graphql /CatalogueOntologies 'mutation { change(members: [{ email: "anonymous", role: "Viewer" }]) { status message } }' > /dev/null
graphql /molgenis 'mutation { change(members: [{ email: "anonymous", role: "Count" }]) { status message } }' > /dev/null
echo "Test data loaded"
