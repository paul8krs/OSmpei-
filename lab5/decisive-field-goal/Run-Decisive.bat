@echo off
setlocal DisableDelayedExpansion
set "display=gtk"
wsl.exe -d Ubuntu --exec grep -qE "rdp_allocate_shared_memory.*Input/output error" /mnt/wslg/weston.log 2>nul
if "%errorlevel%"=="0" set "display=curses"
if /i "%~1"=="text" set "display=curses"
if "%display%"=="curses" echo Starting QEMU in the terminal.
wsl.exe -d Ubuntu --cd "%~dp0." --exec bash -c "nasm -Werror -f bin decisive.asm -o decisive.img && TERM=xterm-256color exec qemu-system-i386 -display %display% -drive file=decisive.img,format=raw,if=floppy,readonly=on -boot order=a"
set "result=%errorlevel%"
if not "%result%"=="0" pause
exit /b %result%
