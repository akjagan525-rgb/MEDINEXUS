@echo off
cd /d "%~dp0"
echo Starting MicroGlu Web Dashboard at http://127.0.0.1:8080/ ...
start "" http://127.0.0.1:8080/
if exist "C:\src\flutter\bin\cache\dart-sdk\bin\dart.exe" (
  "C:\src\flutter\bin\cache\dart-sdk\bin\dart.exe" tool\serve_web.dart build\web 8080
) else (
  dart tool\serve_web.dart build\web 8080
)
pause
