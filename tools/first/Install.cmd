@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Marquee AutoMix setup
set "MQ_SHARE=%~dp0"
set "MQ_ROOT=%LOCALAPPDATA%\MarqueeFirst"
set "LOG=%LOCALAPPDATA%\MarqueeAutoMix.log"
set "STATUS=%MQ_SHARE%music\.marquee-stems\First-status.txt"
set "STEP=Opening the Jellyfin share"
echo Marquee setup started >"%LOG%"
call :progress
if not exist "%MQ_SHARE%music\." goto fail
if not exist "%MQ_ROOT%" mkdir "%MQ_ROOT%"
cd /d "%MQ_ROOT%" || goto fail
set "STEP=Copying and verifying the worker"
call :progress
copy /y "%MQ_SHARE%MarqueeFirst.zip" "runtime.zip" >>"%LOG%" 2>&1 || goto fail
powershell.exe -NoProfile -Command "if ((Get-FileHash -LiteralPath 'runtime.zip').Hash -ne '__SHA__') {throw 'Worker checksum mismatch'}" >>"%LOG%" 2>&1 || goto fail
set "STEP=Extracting Python and DirectML"
call :progress
if exist "%SystemRoot%\System32\tar.exe" (
 "%SystemRoot%\System32\tar.exe" -xf runtime.zip >>"%LOG%" 2>&1 || goto fail
) else (
 powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; Expand-Archive -LiteralPath runtime.zip -DestinationPath . -Force" >>"%LOG%" 2>&1 || goto fail
)
set "STEP=Copying the separation model"
call :progress
copy /y "%MQ_SHARE%MarqueeModel.onnx" "UVR-MDX-NET-Inst_HQ_3.onnx" >>"%LOG%" 2>&1 || goto fail
set "STEP=Checking Python and GPU libraries"
call :progress
".\python.exe" -u -c "import worker; print(worker.ort.get_available_providers()); print(worker.imageio_ffmpeg.get_ffmpeg_exe())" >>"%LOG%" 2>&1 || goto fail
set "STEP=Checking write access to the music cache"
call :progress
".\python.exe" -c "import tempfile,sys; tempfile.NamedTemporaryFile(dir=sys.argv[1]).close()" "%MQ_SHARE%music\.marquee-stems" >>"%LOG%" 2>&1 || goto fail
set "STEP=Setting up automatic startup"
call :progress
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $link=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'MarqueeFirst.lnk')); $link.TargetPath=Join-Path $env:MQ_ROOT 'python.exe'; $link.WorkingDirectory=$env:MQ_ROOT; $link.Arguments='-u worker.py '+[char]34+(Join-Path $env:MQ_SHARE 'music')+[char]34; $link.WindowStyle=7; $link.Save()" >>"%LOG%" 2>&1
if errorlevel 1 echo Startup shortcut failed. Continuing with manual launch.
set "STEP=Starting GPU worker"
call :progress
echo Leave this window open or minimized. Each Saved line is a finished track.
".\python.exe" -u worker.py "%MQ_SHARE%music" 2>>"%LOG%"
:fail
echo Stopped during %STEP%
echo Stopped during %STEP% >>"%LOG%"
(echo Stopped during %STEP%) 2>nul >"%STATUS%"
powershell.exe -NoProfile -Command "Get-Content -LiteralPath $env:LOG -Tail 14"
echo Log saved at "%LOG%"
start "" notepad.exe "%LOG%"
pause
exit /b 1
:progress
echo %STEP%
echo %STEP% >>"%LOG%"
(echo %STEP%) 2>nul >"%STATUS%"
exit /b 0
