@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

where pythonw >nul 2>nul
if %errorlevel%==0 (
    start "" pythonw "tools\playman_builder.py" %*
    exit /b 0
)

where python >nul 2>nul
if %errorlevel%==0 (
    python "tools\playman_builder.py" %*
    if %errorlevel% neq 0 pause
    exit /b %errorlevel%
)

where py >nul 2>nul
if %errorlevel%==0 (
    py -3 "tools\playman_builder.py" %*
    if %errorlevel% neq 0 pause
    exit /b %errorlevel%
)

echo.
echo [ОШИБКА] Python 3 не найден!
echo Установите Python 3.10+ с https://www.python.org/downloads/
echo (при установке отметьте галочку "Add python.exe to PATH").
echo.
pause
exit /b 1
