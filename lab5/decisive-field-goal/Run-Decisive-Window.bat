@echo off
setlocal DisableDelayedExpansion
wsl.exe -d Ubuntu --cd "%~dp0." --exec bash -c "nasm -Werror -f bin decisive.asm -o decisive.img && exec qemu-system-i386 -display gtk -drive file=decisive.img,format=raw,if=floppy,readonly=on -boot order=a"
set "result=%errorlevel%"
if not "%result%"=="0" pause
exit /b %result%
