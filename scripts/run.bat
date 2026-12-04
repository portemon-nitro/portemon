@echo off
rem Run the game with the verified project runtime on Windows.
setlocal
set "ROOT=%~dp0.."
where py >nul 2>nul
if errorlevel 1 (
  echo run.bat: Python 3 is required to resolve the project runtime. 1>&2
  exit /b 1
)
pushd "%ROOT%"
py -3 scripts\runtime.py exec -- app/ %*
set "STATUS=%ERRORLEVEL%"
popd
exit /b %STATUS%
