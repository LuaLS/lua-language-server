@echo off
setlocal
if /i "%TERM%"=="dumb" set "TERM="
set "TMP=%TMP:/=\%"
ninja.exe %*
exit /b %errorlevel%
