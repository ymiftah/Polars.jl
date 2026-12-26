"""python compare.py <chapter>...: compares the tables of the Julia port with those of Python Polars, and lists cells without a port."""
import sys,os,json,re
import polars as pl
from polars.testing import assert_frame_equal
from collections import Counter
B=os.path.join(os.path.dirname(os.path.abspath(__file__)),'build'); SHOW='-q' not in sys.argv
def load(p): return pl.read_ipc(p,memory_map=False)
def eq(a,b,**k):
    try: assert_frame_equal(a,b,rel_tol=1e-9,abs_tol=1e-12,**k); return None
    except AssertionError as e: return re.sub(r'\s+',' ',str(e))[:260]
    except Exception as e: return type(e).__name__+' '+re.sub(r'\s+',' ',str(e))[:260]
def compare(a,b):
    if eq(a,b) is None: return 'same',''
    if a.shape!=b.shape: return 'DIFFERENT',f'shape {b.shape}, Python has {a.shape}'
    if a.columns!=b.columns and sorted(a.columns)!=sorted(b.columns): return 'DIFFERENT',f'columns {b.columns}, Python has {a.columns}'[:300]
    d=[f'{c}: {b.schema[c]}, Python has {a.schema[c]}' for c in a.columns if a.schema[c]!=b.schema[c]]
    if d and eq(a,b,check_dtypes=False,categorical_as_str=True) is None: return 'same values, other types','; '.join(d)[:300]
    if eq(a,b,check_row_order=False) is None: return 'same rows, other order',''
    if sorted(a.columns)==sorted(b.columns) and eq(a,b,check_column_order=False,check_row_order=False) is None: return 'same, other column order',''
    if d and eq(a,b,check_dtypes=False,check_row_order=False,categorical_as_str=True) is None: return 'same rows, other order and types','; '.join(d)[:300]
    return 'DIFFERENT',eq(a,b,check_dtypes=False) or eq(a,b) or ''
tot=Counter(); out={}
for n in [x for x in sys.argv[1:] if not x.startswith('-')]:
    ref={r['id']:r for r in json.load(open(f'{B}/ref/{n}.json'))}; got={}
    if os.path.exists(f'{B}/jl/{n}.tsv'):
        for l in open(f'{B}/jl/{n}.tsv'):
            i,k,t=l.rstrip('\n').split('\t',2); got.setdefault(i,[]).append((k,t))
    c=Counter()
    for i,r in ref.items():
        g=got.get(i)
        if not g: s,t='NOT PORTED',r['kind']
        else:
            k,t=next((x for x in g if x[0]=='table'),next((x for x in g if x[0]!='gap'),g[0]))
            if k=='table':
                p=f'{B}/ref/{i}.arrow'; q=f'{B}/refadj/{i}.arrow'; adj=lambda: compare(load(q),load(f'{B}/jl/{i}.arrow'))[0] if os.path.exists(q) else 'x'
                if not os.path.exists(p): s,t=('same as adjusted Python cell' if adj().startswith('same') else 'no reference'),f"{r['kind']}: {r['info'][:120]}"
                else:
                    s,t2=compare(load(p),load(f'{B}/jl/{i}.arrow')); t=t2+(' | '+t if t else '')
                    if s=='DIFFERENT' and adj().startswith('same'): s,t='same as adjusted Python cell',t[-120:]
            else: s=k
            if s!='gap' and any(x[0]=='gap' for x in g): s,t='gap, workaround: '+s,(t+' | ' if t else '')+'; '.join(x[1] for x in g if x[0]=='gap')
        c[s]+=1; out[i]=(s,t)
        if SHOW and s not in('same','value ok','ran','skip','fails as in the book','same as adjusted Python cell'): print(f'{i:8} {s}: {t}'[:420])
    for i in got:
        if i.startswith('after'):
            for e in got[i]: print('ERROR',i,e[1][:300]); c['error']+=1
        elif i not in ref: print('unknown cell',i)
    tot+=c; print(n,dict(c))
print('total',dict(tot))
