#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
id="${1:-final}"
app=星芽.app
mkdir -p QA/mind QA/spokenActions QA/releaseBuild
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
  if ! bash build.sh > QA/releaseBuild/"$id-build.log" 2>&1; then head -20 QA/releaseBuild/"$id-build.log";exit 1; fi
  head -9 QA/releaseBuild/"$id-build.log"
fi
mkdir -p QA/mind QA/spokenActions QA/releaseBuild
set +e
(cd QA/mind; "../../$app/Contents/MacOS/XingyaLive" --verify-mind --review-images -portraitMode NO -noWings NO -cortexPaused NO -flyDisabled NO -neuralScale 48640 > "$id.log" 2>&1);a=$?
grep -E "checks|FAIL|Rehearsal|Trial|Transferred|UNEXPECTED" "QA/mind/$id.log"
"$app/Contents/MacOS/XingyaLive" --verify-body -portraitMode NO -noWings NO > "QA/releaseBuild/$id-body.log" 2>&1;b=$?
tail -5 "QA/releaseBuild/$id-body.log"
bash QA/spokenActions/run.sh > "QA/spokenActions/$id.log" 2>&1;c=$?
grep -E 'FAIL|REPORT|checks' "QA/spokenActions/$id.log"
"$app/Contents/MacOS/XingyaLive" --verify-local-language -portraitMode NO -noWings NO > "QA/releaseBuild/$id-offline.log" 2>&1;d=$?
grep -E 'FAIL|OFFLINE|UNEXPECTED|checks' "QA/releaseBuild/$id-offline.log"
exit $((a+b+c+d))
