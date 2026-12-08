#!/usr/bin/env python3
"""Apple clang frontend -> Hikari LLVM IR passes -> Apple clang backend."""
import hashlib,json,os,pathlib,re,subprocess,sys,tempfile
APPLE=pathlib.Path(os.environ.get('WCF_APPLE_CLANG') or subprocess.check_output(['xcrun','--find','clang'],text=True).strip())
HIKARI=pathlib.Path(os.environ.get('WCD_HIKARI_CLANG', '/opt/homebrew/opt/llvm@22/bin/clang'))
PLUGIN=pathlib.Path(os.environ.get('WCD_HIKARI_PLUGIN', pathlib.Path.home() / 'Hikari-LLVM/cmake-build-arm64e/libHikari.so'))
args=sys.argv[1:]
if any(pathlib.Path(arg).suffix in ('.s', '.S') for arg in args):
 os.execv(str(APPLE),[str(APPLE),*args])
if '-c' not in args or '-o' not in args:
 if '-dynamiclib' in args: args += ['-Wl,-no_exported_symbols', '-lc++']
 os.execv(str(APPLE),[str(APPLE),*args])
arch=args[args.index('-arch')+1] if '-arch' in args else 'arm64'
if arch not in ('arm64','arm64e'): raise SystemExit('Unsupported architecture '+arch)
output=pathlib.Path(args[args.index('-o')+1]); output.parent.mkdir(parents=True,exist_ok=True)
flags=['-enable-bcfobf','-bcf_prob=20','-bcf_loop=1','-bcf_cond_compl=3',
 '-enable-splitobf','-split_num=3',
 '-enable-subobf','-sub_prob=100','-sub_loop=2',
 '-enable-strcry','-strcry_prob=100',
 '-enable-constenc','-constenc_times=2']
logroot=pathlib.Path(os.environ['WCF_OBFUSCATION_LOG_DIR'])
logroot.mkdir(parents=True,exist_ok=True)
key=output.name+'.'+arch
with tempfile.TemporaryDirectory(prefix='wcf-hikari-ir-') as td:
 raw=pathlib.Path(td)/'apple.ll'; obf=pathlib.Path(td)/'hikari.ll'
 front=[];i=0
 while i<len(args):
  if args[i]=='-o':i+=2;continue
  if args[i]=='-c':i+=1;continue
  front.append(args[i]);i+=1
 subprocess.run([str(APPLE),*front,'-g0','-S','-emit-llvm','-o',str(raw)],check=True)
 triple=re.search(r'target triple = "([^"]+)"',raw.read_text()).group(1)
 # Run IR passes at -O0; LLVM 22 GlobalDCE crashes on Apple legacy PAC metadata.
 command=[str(HIKARI),'-Xclang','-load','-Xclang',str(PLUGIN),'-fpass-plugin='+str(PLUGIN),
  '-target',triple,'-x','ir','-O0','-S','-emit-llvm',str(raw),'-o',str(obf)]
 for flag in flags:command+=['-mllvm',flag]
 with (logroot/(key+'.log')).open('w') as log:
  subprocess.run(command,stdout=log,stderr=subprocess.STDOUT,check=True)
 text=obf.read_text()
 # Downgrade LLVM 22 IR attributes/intrinsics for Apple LLVM 19 backend compatibility.
 text=re.sub(r'\bcaptures\([^()]*\)', '', text)
 text=re.sub(r'\bnocreateundeforpoison\b', '', text)
 text=text.replace('icmp samesign ', 'icmp ')
 text=re.sub(r'(declare void @llvm\.lifetime\.(?:start|end)\.p0)\(ptr', r'\1(i64 immarg, ptr', text)
 text=re.sub(r'(call void @llvm\.lifetime\.(?:start|end)\.p0)\(ptr', r'\1(i64 -1, ptr', text)
 obf.write_text(text)
 if arch=='arm64e' and 'ptrauth.abi-version' in raw.read_text():
  assert 'ptrauth.abi-version' in text, 'Lost Apple pointer-authentication ABI'
 backend=[str(APPLE),'-target',triple,'-x','ir','-O2','-c',str(obf),'-o',str(output)]
 if '-isysroot' in args:backend+=['-isysroot',args[args.index('-isysroot')+1]]
 subprocess.run(backend,check=True)
 events=(logroot/(key+'.log')).read_text()
 assert 'Running Hikari On' in events, 'Hikari did not run'
 report={'architecture':arch,'target':triple,'object':output.name,'flags':flags,
  'plugin_sha256':hashlib.sha256(PLUGIN.read_bytes()).hexdigest(),
  'object_sha256':hashlib.sha256(output.read_bytes()).hexdigest(),
  'source_ir_sha256':hashlib.sha256(raw.read_bytes()).hexdigest(),
  'obfuscated_ir_sha256':hashlib.sha256(obf.read_bytes()).hexdigest(),
  'passes':{p:events.count('Running '+p+' On') for p in ['StringEncryption','BasicBlockSplit','BogusControlFlow','ControlFlowFlattening','Instruction Substitution','ConstantEncryption','FunctionWrapper','IndirectBranch','AntiHooking']},
  'apple_ptrauth_abi_preserved':arch=='arm64e' and 'ptrauth.abi-version' in text}
 (logroot/(key+'.json')).write_text(json.dumps(report,indent=2)+'\n')
 print('Hikari verified:',output.name,arch,json.dumps(report['passes']),flush=True)
