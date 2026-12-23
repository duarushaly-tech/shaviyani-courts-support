@echo off
title Build Shaviyani Courts Support
rem Gets the newest build script and runs it. Everything it makes is in C:\scs.
if not exist C:\scs mkdir C:\scs
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol='Tls12'; Invoke-WebRequest -UseBasicParsing -Uri https://raw.githubusercontent.com/duarushaly-tech/shaviyani-courts-support/scs-build/scs/build-on-pc.ps1 -OutFile C:\scs\build-on-pc.ps1" || goto end
powershell -NoProfile -ExecutionPolicy Bypass -File C:\scs\build-on-pc.ps1 %*
:end
echo.
pause
