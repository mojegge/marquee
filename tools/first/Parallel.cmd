@echo off
setlocal
set "MQ_SHARE=%~dp0"
cd /d "%LOCALAPPDATA%\MarqueeFirst" || goto fail
if not exist python.exe goto fail
if not exist "%MQ_SHARE%music\." goto fail
".\python.exe" -c "import msvcrt, pathlib, hashlib, sys; f=open('worker.lock','a+b'); msvcrt.locking(f.fileno(),msvcrt.LK_NBLCK,1); data=pathlib.Path(sys.argv[1]).read_bytes(); hashlib.sha256(data).hexdigest()=='__SHA__' or sys.exit('Invalid worker checksum'); compile(data,'worker.py','exec'); p=pathlib.Path('worker.new'); p.write_bytes(data); p.replace('worker.py')" "%MQ_SHARE%MarqueeParallel.py"
if errorlevel 1 goto fail
echo Parallel processing enabled. Leave this window open or minimized.
".\python.exe" -u worker.py "%MQ_SHARE%music"
pause
exit /b
:fail
echo Close the old AutoMix worker before starting Parallel AutoMix from the share.
pause
exit /b 1
