@echo off
rem Сборка ОркестраторIIKO.epf из XML-исходников. Поправьте путь к платформе при необходимости.
chcp 65001 > nul
set V8="C:\Program Files\1cv8\8.3.18.1483\bin\1cv8.exe"
set SRC=%~dp0ОркестраторIIKO.xml
set OUT=%~dp0ОркестраторIIKO.epf
set IB=%TEMP%\iiko_empty_ib

if not exist "%IB%\1Cv8.1CD" %V8% CREATEINFOBASE File="%IB%"
%V8% DESIGNER /F "%IB%" /DisableStartupDialogs /LoadExternalDataProcessorOrReportFromFiles "%SRC%" "%OUT%" /Out "%~dp0build.log"
type "%~dp0build.log"
if exist "%OUT%" (echo Готово: %OUT%) else (echo Сборка не удалась, см. build.log)
pause
