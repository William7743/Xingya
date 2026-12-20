"""Conservative visual groups for the IPA tokens used by local EN/ZH G2P."""
# target = jaw, lip rounding, mouth widening, bilabial seal
REST=('REST',[0.,0.,0.,0.])
def base(p):
    if p in 'mbp':return 'MBP',[0.,0.,0.,1.]
    if p in 'fv':return 'FV',[.08,0.,.18,0.]
    if p in 'uʊyʉɥw':return 'U',[.26,.95,0.,0.]
    if p in 'oɔɒ':return 'O',[.46,.78,0.,0.]
    if p in 'iɪeɛj':return 'I',[.26,0.,.85,0.]
    if p in 'aɑæ':return 'A',[.68,0.,.20,0.]
    if p in 'əɐʌɜɚɤ':return 'MID',[.42,.08,.10,0.]
    if p in 'ɹɻrʂʃʒ':return 'RSH',[.18,.28,0.,0.]
    if p in 'tdlnŋszʈɖʧʤʨʥçɕʑkɡgxhɦθð':return 'CONS',[.15,0.,.14,0.]
    return REST

def targets(phonemes):
    result=[]
    for i,p in enumerate(phonemes):
        q=p
        if p in 'ˈˌʰ':
            q=next((c for c in phonemes[i+1:] if base(c)!=REST),'')
        elif p in 'ːˑ˥˦˧˨˩↑↓→↗↘':
            q=next((c for c in reversed(phonemes[:i]) if base(c)!=REST),'')
        result.append(base(q))
    return result
