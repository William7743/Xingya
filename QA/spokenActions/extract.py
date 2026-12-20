"""Extract synthetic ASR transcripts. Do not copy absolute paths or audio."""
from pathlib import Path
import json
root=Path(__file__).resolve().parent
rows=[]
for s in (root.parent/'earloop'/'results.jsonl').read_text().splitlines():
 x=json.loads(s)
 for e in x['events']:
  if 'final' in e:
   rows.append([x['id'],e['final'],e['fast']])
# Preserve the failed pre-fix example and the fresh corrected take separately.
for raw in (root.parent/'earloop'/'barge-candidate.jsonl').read_text().splitlines():
 x=json.loads(raw)
 for e in x['events']:
  if 'final' in e and x['id']=='barge_en_forehead':
   rows.append(["en_rightforehead_barge_corrected",e['final'],e['fast']])
(root/'fixtures.json').write_text(json.dumps(rows,ensure_ascii=False,indent=2)+'\n')
