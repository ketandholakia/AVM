@echo off
rem Launches AWM.exe for local testing. The app reads AWM_APP_PASSWORD,
rem falling back to Database.Password in AWM.ini for development.
rem Works by double-click or from any shell: run.cmd
setlocal
cd /d "%~dp0"
start "" AWM.exe
