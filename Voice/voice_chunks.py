"""Conservative punctuation-first splitting; no synthesis or external service."""
import re
_ABBREVIATIONS={'mr','mrs','ms','dr','prof','st','vs','etc','sr','jr','e.g','i.e'}
def _ends(text):
    for i,c in enumerate(text):
        if c in '。！？!?；;，,:：':yield i+1,c in '。！？!?；;'
        elif c=='.' and (i+1==len(text) or text[i+1].isspace()):
            prefix=text[:i].lower();word=prefix.split()[-1] if prefix.split() else ''
            if word not in _ABBREVIATIONS and not (len(word)==1 and word.isalpha()):yield i+1,True

def split_small(text,english,first=True):
    text=text.strip()
    while text:
        budget=(72 if english else 20) if first else (128 if english else 36)
        minimum=16 if english else 6
        candidates=list(_ends(text))
        # A short complete sentence is valid, including a direct acknowledgement.
        cut=next((end for end,strong in candidates if end<=budget and (strong or end>=minimum)),None)
        if cut is None:
            if len(text)<=budget:cut=len(text)
            else:
                # Prefer a nearby punctuation mark over a mid-clause split.
                cut=next((end for end,strong in candidates if budget<end<=budget+minimum),None)
                if cut is None:
                    spaces=list(re.finditer(r'\s',text[:budget])) if english else []
                    cut=spaces[-1].end() if spaces else budget
        part,text=text[:cut].strip(),text[cut:].strip()
        if part:yield part;first=False
