@echo off
rem Installs @NAME@ for you, with no password. The app goes in %LOCALAPPDATA%\Programs\@NAME@, and
rem the Start menu gets an entry for it. Run it again with a newer version to update.
rem
rem     Install.cmd            install or update
rem     Install.cmd /remove    take the app away again. Your pages and settings stay.
setlocal
set "HERE=%~dp0"
set "HERE=%HERE:~0,-1%"
set "APP=%LOCALAPPDATA%\Programs\@NAME@"
set "EXE=%APP%\bin\@PROGRAM@.exe"
set "LINK=%APPDATA%\Microsoft\Windows\Start Menu\Programs\@NAME@.lnk"
set "TYPES=HKCU\Software\Classes"
set "LISTED=HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\@NAME@"
title @NAME@

rem A program that's open can't be changed
if exist "%EXE%" (
  2>nul ( (call )>>"%EXE%" ) || (
    echo @NAME@ is open. Close it, then run this again.
    goto failed
  )
)
if /i "%~1"=="/remove" goto remove

if not exist "%HERE%\bin\@PROGRAM@.exe" (
  echo Unpack all of the zip file first. Then run Install.cmd in the folder that you unpacked.
  goto failed
)
if /i "%HERE%"=="%APP%" goto entries

rem The new copy is whole before it takes the place of the old one
echo Installing @NAME@...
if exist "%APP%.new" rd /s /q "%APP%.new"
robocopy "%HERE%" "%APP%.new" /e /mt /r:2 /w:1 /nfl /ndl /njh /njs /np >nul
if errorlevel 8 (
  echo Windows could not copy @NAME@ to "%APP%". Is the disk full?
  rd /s /q "%APP%.new" 2>nul
  goto failed
)
if exist "%APP%.old" rd /s /q "%APP%.old"
if exist "%APP%" move "%APP%" "%APP%.old" >nul || (
  echo Windows is using the folder "%APP%". Close what has it open, then run this again.
  rd /s /q "%APP%.new"
  goto failed
)
move "%APP%.new" "%APP%" >nul || (
  if exist "%APP%.old" move "%APP%.old" "%APP%" >nul
  goto failed
)
if exist "%APP%.old" rd /s /q "%APP%.old"

:entries
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = (New-Object -ComObject WScript.Shell).CreateShortcut($env:LINK); $s.TargetPath = $env:EXE; $s.WorkingDirectory = $env:USERPROFILE; $s.Description = 'Write pages with sums, tables, diagrams and code that runs'; $s.Save()" || goto failed

rem Windows offers @NAME@ in Open with, and what opened these files before still does
reg add "%TYPES%\@NAME@.File" /ve /d "@NAME@ page" /f >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "$q = [char]34; New-Item -Force -Path 'HKCU:\Software\Classes\@NAME@.File\shell\open\command' -Value ($q + $env:EXE + $q + ' ' + $q + '%%1' + $q) | Out-Null" || goto failed
for %%t in (.md .markdown .pdf) do reg add "%TYPES%\%%t\OpenWithProgids" /v "@NAME@.File" /t REG_NONE /f >nul
rem Windows' settings list @NAME@ under Default apps, where you can choose it for these files
reg add "HKCU\Software\@NAME@\Capabilities" /v ApplicationName /d "@NAME@" /f >nul
reg add "HKCU\Software\@NAME@\Capabilities" /v ApplicationDescription /d "Write pages with sums, tables, diagrams and code that runs" /f >nul
for %%t in (.md .markdown .pdf) do reg add "HKCU\Software\@NAME@\Capabilities\FileAssociations" /v %%t /d "@NAME@.File" /f >nul
reg add "HKCU\Software\RegisteredApplications" /v "@NAME@" /d "Software\@NAME@\Capabilities" /f >nul

rem The list of installed apps in Windows' settings, which can take it away
reg add "%LISTED%" /v DisplayName /d "@NAME@" /f >nul
reg add "%LISTED%" /v DisplayIcon /d "%EXE%" /f >nul
reg add "%LISTED%" /v InstallLocation /d "%APP%" /f >nul
reg add "%LISTED%" /v UninstallString /d "cmd.exe /d /c \"\"%APP%\Install.cmd\" /remove\"" /f >nul
reg add "%LISTED%" /v NoModify /t REG_DWORD /d 1 /f >nul
reg add "%LISTED%" /v NoRepair /t REG_DWORD /d 1 /f >nul

echo @NAME@ is installed. It is in your Start menu.
if /i not "%~1"=="/quiet" start "" "%EXE%"
exit /b 0

:failed
if /i not "%~1"=="/quiet" pause
exit /b 1

:remove
cd /d "%TEMP%"
del "%LINK%" 2>nul
for %%t in (.md .markdown .pdf) do reg delete "%TYPES%\%%t\OpenWithProgids" /v "@NAME@.File" /f >nul 2>nul
reg delete "%TYPES%\@NAME@.File" /f >nul 2>nul
reg delete "%LISTED%" /f >nul 2>nul
reg delete "HKCU\Software\@NAME@\Capabilities" /f >nul 2>nul
reg delete "HKCU\Software\RegisteredApplications" /v "@NAME@" /f >nul 2>nul
rem What @NAME@ told Windows of itself to show notifications
reg delete "%TYPES%\AppUserModelId\@ID@" /f >nul 2>nul
reg delete "%TYPES%\CLSID\{@CLASS@}" /f >nul 2>nul
echo @NAME@ is gone. Your pages and settings are still there.
rem This file goes too. The goto with no place ends the script, and the rest of its line still runs.
(goto) 2>nul & rd /s /q "%APP%"
