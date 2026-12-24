#!/bin/bash
# Writes the Vale config and rules next to this script.
set -eu
cd "$(dirname "$0")"
mkdir -p vale/styles/Chat
cat > vale/vale.ini <<'E'
StylesPath = styles
MinAlertLevel = warning
[*.md]
BasedOnStyles = Chat
E
cd vale/styles/Chat
cat > Characters.yml <<'E'
extends: existence
message: "Remove '%s': no em dashes, arrows, box drawing or emoji."
level: error
nonword: true
tokens:
  - '—'
  - ' – '
  - '[←-⇿➔-➾]'
  - '[─-╿]'
  - '[🌀-🫿☀-➓]'
E
cat > Stock.yml <<'E'
extends: existence
message: "Cut or replace the stock phrase '%s'."
level: error
ignorecase: true
tokens:
  - pivotal
  - serves as
  - testament
  - delv(?:e|es|ing)
  - boasts
  - underscores
  - "it(?:'|’)s (?:important|worth) (?:to note|noting)"
  - "here(?:'|’)s the thing"
  - best practices suggest
  - robust
  - seamless(?:ly)?
  - leverag(?:e|es|ing)
  - great question
  - "you(?:'|’)re (?:absolutely )?right"
  - happy to help
  - hope this helps
  - let me know if
  - "in (?:summary|conclusion)"
E
cat > NotXButY.yml <<'E'
extends: existence
message: "Say what it is. Drop the 'not X, it's Y' in '%s'."
level: error
ignorecase: true
tokens:
  - "(?:isn|aren|wasn)(?:'|’)t (?:just |only |merely )?[^.,;]{1,40}[,;] (?:it|they|that)(?:'|’)(?:s|re)"
  - "not (?:just|only|merely) [^.,;]{1,40}[,;] (?:but|it)"
E
cat > Ensuring.yml <<'E'
extends: existence
message: "Drop the trailing '%s'."
level: error
ignorecase: true
nonword: true
tokens:
  - ', (?:ensuring|highlighting|underscoring|showcasing) '
E
cat > Headings.yml <<'E'
extends: capitalization
message: "Use sentence case in the heading '%s'."
level: warning
scope: heading
match: $sentence
threshold: 0.5
exceptions: [Claude, Vale, Docker, GitHub, Slack, ClickUp, NATS, HTTP, API, MCP, Git, Linux, Python]
E
