"""Convert and verify only the ordered stroke medians of Make Me a Hanzi."""
from pathlib import Path
import hashlib,json,struct,sys
root=Path(__file__).resolve().parent
raw=Path(sys.argv[1]) if len(sys.argv)>1 else root/'graphics.txt'
assert hashlib.sha256(raw.read_bytes()).hexdigest()=='a28c478b5178e98f67f510b2d52fde08a69dc664654ef43498253b9b764d46ee'
notice=b"""XY-STROKES v1
2026-12-20. Xingya extracted only the ordered stroke medians from Make Me a Hanzi graphics.txt and recoded them in indexed little-endian Float32 form. Source revision bddc96d41bef78427ed0e034e9f7e31d71fd1b92. Derived from Arphic PL KaitiM GB and Arphic PL UKai. Copyright 1999 Arphic Technology Co., Ltd. No warranty. Free use of this modified data is granted to all recipients under the Arphic Public License. Full license in APL. See COPYING and NOTICE.md.
"""
assert len(notice)<=508
d={}
for line in raw.open():
 x=json.loads(line)
 assert ord(x['character']) not in d
 d[ord(x['character'])]=x['medians']
idx=bytearray(notice.ljust(508,b' '))+struct.pack('<I',len(d))
table=bytearray()
for code,records in sorted(d.items()):
 idx+=struct.pack('<II',code,512+len(d)*8+len(table))
 table+=struct.pack('B',len(records))
 for stroke in records:
  table+=struct.pack('B',len(stroke))
  for xy in stroke:table+=struct.pack('<ff',*xy)
output=root/'medians.xy'
output.write_bytes(idx+table)
print(len(d),'glyphs',len(table)+len(idx),'bytes',hashlib.sha256(output.read_bytes()).hexdigest())
