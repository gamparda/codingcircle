@echo off
setlocal EnableExtensions
rem Runs the game straight from this source folder with Godot 4.7.2 (no export or installer needed).
rem Godot is taken from %GODOT%, then the winget install, then PATH. Arguments are ignored on purpose.
rem NOTE: a source run uses the same save folder as the installed game
rem (%APPDATA%\Godot\app_userdata\Cat War- Battlefield), so its progress is shared.
cd /d "%~dp0"

set "GODOT_EXE="
if defined GODOT if exist "%GODOT%" set "GODOT_EXE=%GODOT%"
if not defined GODOT_EXE (
  for /d %%D in ("%LOCALAPPDATA%\Microsoft\WinGet\Packages\GodotEngine.GodotEngine*") do (
    if exist "%%~fD\Godot_v4.7.2-stable_win64.exe" set "GODOT_EXE=%%~fD\Godot_v4.7.2-stable_win64.exe"
  )
)
if not defined GODOT_EXE (
  for %%G in (godot.exe Godot_v4.7.2-stable_win64.exe) do if not defined GODOT_EXE if not "%%~$PATH:G"=="" set "GODOT_EXE=%%~$PATH:G"
)
if not defined GODOT_EXE (
  echo Godot 4.7.2 was not found.
  echo Install it with:  winget install --id GodotEngine.GodotEngine --exact --version 4.7.2
  echo or set the GODOT environment variable to Godot's .exe path.
  pause
  exit /b 1
)

rem The first run imports the images and sounds once (about a minute).
if not exist ".godot\imported" (
  echo Importing project resources for the first run...
  "%GODOT_EXE%" --headless --editor --import --path "%~dp0." >nul 2>&1
)

start "" "%GODOT_EXE%" --path "%~dp0."
