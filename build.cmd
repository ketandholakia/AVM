@echo off
rem Builds AWM.exe (Delphi 13, Win32, static link). Works from any cwd.
call "C:\Program Files (x86)\Embarcadero\Studio\37.0\bin\rsvars.bat"
if errorlevel 1 exit /b 1
cd /d "%~dp0"
dcc32 -B AWM.dpr
