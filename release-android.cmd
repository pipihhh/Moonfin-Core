@echo off
rem Runs release-android.sh with the bash of Git for Windows. Do not use a plain
rem "bash": C:\Windows\System32\bash.exe starts WSL, which cannot build this.
setlocal
set "BASH_EXE="

for /f "delims=" %%G in ('where git 2^>nul') do (
  call :try "%%~dpG..\bin\bash.exe"
  call :try "%%~dpG..\..\bin\bash.exe"
)
call :try "%ProgramFiles%\Git\bin\bash.exe"
call :try "%LocalAppData%\Programs\Git\bin\bash.exe"

if not defined BASH_EXE goto :no_bash
cd /d "%~dp0"
"%BASH_EXE%" ./release-android.sh %*
set "RC=%ERRORLEVEL%"
goto :end

:no_bash
echo Git for Windows was not found. Install it from https://git-scm.com/download/win 1>&2
set "RC=1"

:end
rem Keep the window open after a double-click, which runs without arguments.
if not "%~1"=="" exit /b %RC%
setlocal EnableDelayedExpansion
set "CL=!cmdcmdline!"
if not "!CL:%~nx0=!"=="!CL!" pause
exit /b %RC%

:try
if not defined BASH_EXE if exist %1 set "BASH_EXE=%~f1"
exit /b 0
