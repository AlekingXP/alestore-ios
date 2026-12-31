# El otro lado de la comparación. Lo llama correr.sh con el programa ya compilado y el archivo del que sale el número primo.
import hashlib,random,re,subprocess,sys,threading,time
programa,fuente=sys.argv[1:]
g=subprocess.Popen([programa],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,bufsize=1<<16)
def pide(l):
    g.stdin.write(l+"\n"); g.stdin.flush(); return g.stdout.readline().rstrip("\n")
def lote(ls):
    t=threading.Thread(target=lambda:(g.stdin.write("\n".join(ls)+"\n"),g.stdin.flush())); t.start()
    s=[g.stdout.readline().rstrip("\n") for _ in ls]; t.join(); return s
H=lambda x:"" if x==0 else x.to_bytes((x.bit_length()+7)//8,"big").hex()
random.seed(20261231)
F=2**64-1
def num(m):   # con palabras extremas a menudo: ahí es donde falla una división hecha a mano
    n=random.randint(1,m); return sum(random.choice([0,1,F,F-1,1<<63,(1<<63)-1,random.getrandbits(64),random.getrandbits(64),random.getrandbits(64)])<<(64*i) for i in range(n))
bien=mal=0
def cuenta(que,pares):
    global bien,mal
    s=lote([a for a,_ in pares])
    m=[(a,e,x) for (a,e),x in zip(pares,s) if e!=x]
    print(f"{que}: {len(pares)-len(m)} de {len(pares)}"); mal+=len(m); bien+=len(pares)-len(m)
    for x in m[:2]: print("   ",x)
cuenta("SHA-256 de la prueba contra Python",[(f"sha {d.hex()}",hashlib.sha256(d).hexdigest()) for d in [random.randbytes(random.randint(0,300)) for _ in range(500)]])
cuenta("suma",[(f"+ {H(a)} {H(b)}",H(a+b)) for a,b in [(num(9),num(9)) for _ in range(20000)]])
cuenta("resta",[(f"- {H(max(a,b))} {H(min(a,b))}",H(abs(a-b))) for a,b in [(num(9),num(9)) for _ in range(20000)]])
cuenta("producto",[(f"* {H(a)} {H(b)}",H(a*b)) for a,b in [(num(9),num(9)) for _ in range(20000)]])
c=[(num(12),num(8) or 1) for _ in range(200000)]
c+=[((q*b+r),b) for b,q,r in [(num(6) or 1,num(6),0) for _ in range(20000)]]+[(q*b+b-1,b) for b,q in [(num(6) or 1,num(6)) for _ in range(20000)]]
cuenta("división y resto",[(f"/ {H(a)} {H(b)}",f"{H(a//b)} {H(a%b)}") for a,b in c])
cuenta("desplazar a la izquierda",[(f"<< {H(a)} {k}",H(a<<k)) for a,k in [(num(6),random.randint(0,200)) for _ in range(5000)]])
cuenta("desplazar a la derecha",[(f">> {H(a)} {k}",H(a>>k)) for a,k in [(num(6),random.randint(0,400)) for _ in range(5000)]])
N=int(re.sub(r"[\\\s]","",re.search(r'N_Hex = """(.*?)"""',open(fuente).read(),re.S).group(1)),16)
def primo(n):
    d,r=n-1,0
    while d%2==0: d//=2; r+=1
    def pasa(a):
        x=pow(a,d,n)
        return x in(1,n-1) or any((x:=x*x%n)==n-1 for _ in range(r-1))
    return n%2==1 and all(pasa(random.randrange(2,n-1)) for _ in range(40))
seguro=N.bit_length()==2048 and primo(N) and primo((N-1)//2)
print("el número del grupo: 2048 bits, primo, y su mitad también:",seguro)
cuenta("potencia módulo el primo de 2048 bits",[(f"^ {H(a)} {H(b)} {H(N)}",H(pow(a,b,N))) for a,b in [(random.getrandbits(2048),random.getrandbits(random.choice([1,64,255,256,512]))) for _ in range(200)]])
# el otro lado, escrito aquí desde la descripción del protocolo
h=lambda *x:hashlib.sha256(b"".join(x)).digest(); P=lambda x:x.to_bytes(256,"big"); I=lambda b:int.from_bytes(b,"big")
k=I(h(P(N),P(2))); ok=0; ceros=0; T=time.time(); V=400
for i in range(V):
    usuario=random.choice(["a@b.co","persona@ejemplo.com","ñandú@ejemplo.com"]); clave=random.randbytes(32); sal=random.randbytes(random.choice([8,16,20,32]))
    x=I(h(sal,h(b":"+clave))); v=pow(2,x,N)
    A=bytes.fromhex(pide("A"))
    while True:
        b=random.getrandbits(256); B=(k*v+pow(2,b,N))%N
        if i%40 or B>>2040==0: break   # a veces, a propósito, una B que empieza por cero
    ceros+=B>>2040==0
    u=I(h(A,P(B))); S=pow(I(A)*pow(v,u,N),b,N); K=h(P(S))
    M=h(bytes(p^q for p,q in zip(h(P(N)),h(P(2)))),h(usuario.encode()),sal,A,P(B),K)
    m,kk=pide(f"M {usuario.encode().hex()} {clave.hex()} {sal.hex()} {P(B).hex()}").split()
    r=pide("V "+h(A,M,K).hex()); f=pide("V "+h(A,M,K+b"x").hex())
    ok+=m==M.hex() and kk==K.hex() and r=="true" and f=="false"
print(f"acceso SRP completo contra otra implementación: {ok} de {V} ({ceros} con B empezando por cero), {1000*(time.time()-T)/V:.0f} ms cada uno")
trampa=[]
for B in (0,N):   # con estas dos, cualquiera pasaría por Apple sin saber nada
    pide("A"); trampa.append(pide("M 61 62 63 "+P(B).hex())=="nada nada")
print("rechaza una B igual a 0 y otra igual a N:",all(trampa))
mal+=V-ok+(not seguro)+trampa.count(False)
print("mal en total:",mal)
sys.exit(mal>0)
