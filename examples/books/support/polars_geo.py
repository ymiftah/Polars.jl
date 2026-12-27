"""Stand-in for the book's Rust plugin: same formulas (geo crate: mean radius 6371008.8 m, point in polygon)."""
import numpy as np, polars as pl
@pl.api.register_expr_namespace("geo")
class Geo:
    def __init__(self, e): self.e=e
    def haversine_distance(self, to):
        def f(s):
            a,b=s; lo1,la1,lo2,la2=(np.radians(x.list.get(i).to_numpy()) for x in(a,b) for i in(0,1))
            h=np.sin((la2-la1)/2)**2+np.cos(la1)*np.cos(la2)*np.sin((lo2-lo1)/2)**2
            return pl.Series(6371008.8*2*np.arcsin(np.sqrt(h)))
        return pl.map_batches([self.e,to],f,return_dtype=pl.Float64)
    def point_in_polygon(self, poly):
        def f(s):
            p,q=s; x,y=(p.list.get(i).to_numpy() for i in(0,1)); out=np.zeros(len(p),bool); h=q.hash().to_numpy()
            for k in np.unique(h):
                I=np.flatnonzero(h==k); P=np.array(q[int(I[0])].to_list()); X,Y=P[:,0],P[:,1]; X2,Y2=np.roll(X,-1),np.roll(Y,-1); px,py=x[I,None],y[I,None]
                with np.errstate(all='ignore'): c=((Y>py)!=(Y2>py))&(px<(X2-X)*(py-Y)/(Y2-Y)+X)
                out[I]=c.sum(1)%2==1
            return pl.Series(out)
        return pl.map_batches([self.e,pl.col(poly) if isinstance(poly,str) else poly],f,return_dtype=pl.Boolean)
