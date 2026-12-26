"""python extract.py <guide clone> <cookbook clone>: writes the code cells of the notebooks to build/src/<chapter>.json, and .py to read them."""
import json,glob,sys,os,re
G,C=sys.argv[1:3]; out=os.path.join(os.path.dirname(os.path.abspath(__file__)),'build','src'); os.makedirs(out,exist_ok=True)
for tag,files in (('g',sorted(glob.glob(G+'/ch*.ipynb'))),('c',sorted(glob.glob(C+'/Chapter*/ch*.ipynb')))):
    for f in files:
        name=tag+re.search(r'ch(\d+)\.ipynb',f).group(1); lines=[]; cells=[]
        for x in json.load(open(f))['cells']:
            s=''.join(x['source'])
            if x['cell_type']=='markdown': lines+=['#~ '+l for l in s.splitlines() if l.startswith('#')]
            elif x['cell_type']=='code': cells.append(s); lines.append(f'# %% [{name}-{len(cells):02d}]\n'+s)
        open(f'{out}/{name}.py','w').write('\n'.join(lines)+'\n'); json.dump(cells,open(f'{out}/{name}.json','w'))
        print(name,len(cells),'cells')
