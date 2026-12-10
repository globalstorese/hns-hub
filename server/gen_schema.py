import re, sys
src = open(sys.argv[1]).read()
src = re.sub(r'--[^\n]*', '', src)
stmts = [re.sub(r'\s+', ' ', s).strip() for s in src.split(';')]
stmts = [s for s in stmts if s]
out = ['// Generated from server/schema.sql - do not edit by hand.', '', 'new const KT_SCHEMA[][] = {']
for i, s in enumerate(stmts):
    assert '"' not in s and '^' not in s
    out.append('\t"' + s + '"' + (',' if i < len(stmts) - 1 else ''))
out.append('};')
open(sys.argv[2], 'w').write('\n'.join(out) + '\n')
print(len(stmts), 'statements, longest', max(map(len, stmts)))
