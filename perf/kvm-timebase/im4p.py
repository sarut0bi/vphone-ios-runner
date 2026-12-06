import sys
def rd(b,i):
    t=b[i]; i+=1
    l=b[i]; i+=1
    if l&0x80:
        n=l&0x7f; l=int.from_bytes(b[i:i+n],'big'); i+=n
    return t,i,l
b=open(sys.argv[1],'rb').read()
t,i,l=rd(b,0); assert t==0x30
end=i+l; k=0
while i<end:
    t,j,l=rd(b,i)
    v=b[j:j+l]
    print(k,hex(t),l, v[:16] if t!=0x04 or l<64 else v[:8].hex(), )
    if t==0x04 and l>1000: open(sys.argv[2],'wb').write(v)
    if t==0x04 and k>3: print("  maybe KBAG/extra")
    i=j+l; k+=1
