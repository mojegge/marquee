@echo off
setlocal
set "MQ_SHARE=%~dp0"
echo Installing the Marquee GPU worker for this user. It will resume at sign-in.
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $src=Join-Path $env:MQ_SHARE 'MarqueeFirst.zip'; $music=Join-Path $env:MQ_SHARE 'music'; $dir=Join-Path $env:LOCALAPPDATA 'MarqueeFirst'; if (!(Test-Path -LiteralPath $music)) {throw 'Open this installer from the Jellyfin share'}; if ((Get-FileHash -LiteralPath $src).Hash -ne '__SHA__') {throw 'Invalid worker package'}; Expand-Archive -LiteralPath $src -DestinationPath $dir -Force; $shell=New-Object -ComObject WScript.Shell; $link=$shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'MarqueeFirst.lnk')); $link.TargetPath=Join-Path $dir 'python.exe'; $link.WorkingDirectory=$dir; $link.Arguments='-u worker.py '+[char]34+$music+[char]34; $link.WindowStyle=7; $link.Save()"
if errorlevel 1 goto fail
cd /d "%LOCALAPPDATA%\MarqueeFirst" || goto fail
echo Keep this window open or minimized while splitting songs.
python.exe -u worker.py "%MQ_SHARE%music"
:fail
pause
