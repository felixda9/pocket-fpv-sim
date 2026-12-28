@echo off
setlocal
set "SD="
for %%D in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
  if not defined SD if exist "%%D:\RADIO\" if exist "%%D:\SCRIPTS\TOOLS\" set "SD=%%D:"
)
if not defined SD (
  echo Radio not found. Plug it in by USB and choose "USB Storage" on its screen.
  goto end
)
rem drop old compiled copies so the radio picks up the new files
del /q "%SD%\SCRIPTS\TOOLS\FPVSim.luac" "%SD%\SCRIPTS\FPVSIM\*.luac" 2>nul
xcopy "%~dp0SDCARD\SCRIPTS" "%SD%\SCRIPTS" /e /i /y /q || goto fail
echo Installed on %SD%  Eject the drive, then press SYS on the radio and pick FPV Sim.
goto end
:fail
echo Copy failed. Check that the SD card is not full or write protected.
:end
if not "%~1"=="/q" pause
