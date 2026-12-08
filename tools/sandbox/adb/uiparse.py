import sys,re,html
x=open(sys.argv[1],encoding='utf-8').read(); find=None
if len(sys.argv)>2 and sys.argv[2]=='--find': find=sys.argv[3].lower(); nth=int(sys.argv[4])
hits=[]
for m in re.finditer(r'<node [^>]*>',x):
  n=m.group(0); g=lambda k: html.unescape((re.search(k+r'="([^"]*)"',n) or re.search('()','')).group(1))
  t,d,c,b=g('text'),g('content-desc'),g('class').split('.')[-1],g('bounds')
  if not (t or d or 'Edit' in c): continue
  x1,y1,x2,y2=map(int,re.findall(r'\d+',b)); lab=(t+' | '+d).replace('\n',' / ')
  if find is None: print(c, repr(lab[:70]), (x1+x2)//2, (y1+y2)//2)
  elif find in lab.lower() or (find.startswith('edit#') and 'Edit' in c): hits.append(((x1+x2)//2,(y1+y2)//2))
if find is not None:
  if find.startswith('edit#'): hits=[h for i,h in enumerate(hits)]; nth=int(find[5:])
  if len(hits)>nth: print(*hits[nth])
