@echo off
rem Run the game with the verified project runtime on Windows.
setlocal
set "ROOT=%~dp0.."
set "GIT_EXE="
for /f "delims=" %%I in ('where git 2^>nul') do if not defined GIT_EXE set "GIT_EXE=%%I"
set "BASH_EXE="
if defined GIT_EXE (
  for %%I in ("%GIT_EXE%") do set "GIT_DIR=%%~dpI"
  if exist "%GIT_DIR%..\bin\bash.exe" set "BASH_EXE=%GIT_DIR%..\bin\bash.exe"
  if not defined BASH_EXE if exist "%GIT_DIR%bash.exe" set "BASH_EXE=%GIT_DIR%bash.exe"
)
if not defined BASH_EXE if exist "%ProgramFiles%\Git\bin\bash.exe" set "BASH_EXE=%ProgramFiles%\Git\bin\bash.exe"
if not defined BASH_EXE (
  echo run.bat: Git for Windows ^(Git Bash^) is required to resolve the project runtime. Install Git for Windows and retry. 1>&2
  exit /b 1
)
pushd "%ROOT%"
"%BASH_EXE%" scripts/runtime.sh exec -- app/ %*
set "STATUS=%ERRORLEVEL%"
popd
exit /b %STATUS%
