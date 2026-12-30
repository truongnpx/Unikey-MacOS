# Sinh ca kiểm thử gõ từng phím từ Viet74K (https://github.com/duyet/vietnamese-wordlist). Dùng để tạo lại tests/words.tsv.
import unicodedata as U, random, re, sys
random.seed(1)
words=[l.strip().lower() for l in open('viet74k.txt',encoding='utf-8')]
sylls=set(); multi=[]
for w in words:
    parts=w.split()
    if all(re.fullmatch(r"[a-zàáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]+",p) for p in parts):
        sylls.update(parts)
        if len(parts)>1: multi.append(w)
VOW=set("aeiouy")
TONE={'\u0301':'s','\u0300':'f','\u0309':'r','\u0303':'x','\u0323':'j'}
VTONE={'\u0301':'1','\u0300':'2','\u0309':'3','\u0303':'4','\u0323':'5'}
def units(s,mode):
    d=U.normalize('NFD',U.normalize('NFC',s)); out=[]; tone=None
    for ch in d:
        if ch in TONE:
            tone=(TONE if mode=='T' else VTONE)[ch]
        elif ch=='\u0302': out[-1][1]+= (out[-1][0] if mode=='T' else '6')
        elif ch=='\u0306': out[-1][1]+= ('w' if mode=='T' else '8')
        elif ch=='\u031b': out[-1][1]+= ('w' if mode=='T' else '7')
        else: out.append([ch,''])
    # đ: NFD giữ nguyên 'đ'
    res=[]
    for b,m in out:
        if b=='đ': res.append(('d','d' if mode=='T' else '9',False))
        else: res.append((b,m,b in VOW))
    return res,tone
def keys(s,mode,pos):
    us,t=units(s,mode); k=''.join(b+m for b,m,_ in us)
    if not t: return k
    if pos=='end': return k+t
    last=max(i for i,(b,m,v) in enumerate(us) if v)
    return ''.join(b+m for b,m,_ in us[:last+1])+t+''.join(b+m for b,m,_ in us[last+1:])
L=[]
def add(mode,kk,exp): L.append(f"{mode}\t{kk}\t{exp}")
for s in sorted(sylls):
    for mode in 'TV':
        add(mode,keys(s,mode,'end'),s)
        add(mode,keys(s,mode,'mid'),s)
        cap=s[0].upper()+s[1:]
        ck=keys(s,mode,'end'); add(mode,ck[0].upper()+ck[1:],cap)
    if 'ươ' in s: add('T',keys(s,'T','end').replace('uwow','uow'),s)
for w in random.sample(multi,min(4000,len(multi))):
    for mode in 'TV':
        add(mode,' '.join(keys(p,mode,'end') for p in w.split()),w)
print(len(sylls),len(multi),len(L),file=sys.stderr)
open('cases.tsv','w',encoding='utf-8').write('\n'.join(L)+'\n')
