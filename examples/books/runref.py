"""python runref.py <chapter>: runs the cells of a chapter as they are, and saves the table that each one shows as the reference.
With ADJ=1, the cells are adjusted first (see Adj) and the results go to build/refadj."""
import sys,json,ast,os,io,traceback,contextlib,warnings,signal
warnings.filterwarnings('ignore')
sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),"support")); import polars as pl
base=os.path.join(os.path.dirname(os.path.abspath(__file__)),'build'); name=sys.argv[1]; ADJ=os.environ.get('ADJ')
out=os.path.join(base,'refadj' if ADJ else 'ref'); work=os.path.join(base,f'work/{name}' if name[0]=='g' else f'cookbook/Chapter{name[1:]}')
cells=json.load(open(f'{base}/src/{name}.json')); os.chdir(work); sys.path.insert(0,work)
os.makedirs(out,exist_ok=True)
g={'__name__':'__main__','display':lambda *a,**k:None}; res=[]
class Adj(ast.NodeTransformer):
    # ADJ=1: pins down what the cells leave undefined, and lets those run that fail in this version of Python Polars
    def visit_Call(self,n):
        self.generic_visit(n); a=getattr(n.func,'attr',''); have={k.arg for k in n.keywords}
        kw=lambda k,v: n.keywords.append(ast.keyword(k,ast.Constant(v))) if k not in have else None
        if a=='group_by': kw('maintain_order',True)
        if a in('read_json','read_ndjson','scan_ndjson'): kw('infer_schema_length',None)
        if a=='set_sorted': return n.func.value
        return n
class TO(Exception): pass
def h(*a): raise TO('time limit')
signal.signal(signal.SIGALRM,h)
for i,s in enumerate(cells,1):
    cid=f'{name}-{i:02d}'
    src='\n'.join('' if l.lstrip().startswith(('%','!')) else l for l in s.split('\n')); buf=io.StringIO(); v=None
    try:
        signal.alarm(60)
        t=ast.parse(src)
        if ADJ: t=ast.fix_missing_locations(Adj().visit(t))
        with contextlib.redirect_stdout(buf):
            last=t.body.pop() if t.body and isinstance(t.body[-1],ast.Expr) else None
            exec(compile(t,cid,'exec'),g)
            if last is not None: v=eval(compile(ast.Expression(last.value),cid,'eval'),g)
        if isinstance(v,pl.LazyFrame): v=v.collect()
        if isinstance(v,pl.Series): v=v.to_frame(v.name or 'series')
        if isinstance(v,pl.DataFrame) and v.estimated_size()>1e9: r=('value',f'{v.shape}, too large to save')
        elif isinstance(v,pl.DataFrame):
            try: v.write_ipc(f'{out}/{cid}.arrow',compat_level=pl.CompatLevel.oldest()); r=('table',str(v.shape))
            except BaseException as e: r=('table-unsaved',repr(e)[:150])
        else: r=('value',repr(v)[:200]) if v is not None else ('ran','')
    except BaseException as e: r=('error',(type(e).__name__+': '+str(e))[:200].replace('\n',' '))
    finally: signal.alarm(0)
    o=buf.getvalue().strip()
    res.append(dict(id=cid,kind=r[0],info=r[1],out=o[:1500]))
json.dump(res,open(f'{out}/{name}.json','w'),indent=1)
from collections import Counter; print(name,dict(Counter(r['kind'] for r in res)))
for r in res:
    if r['kind'] in('error','table-unsaved'): print('  ',r['id'],r['info'][:190])
