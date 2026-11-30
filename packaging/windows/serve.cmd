@echo off
REM Start the loopback API and the operator console. Token prints in this window.
"%~dp0nova.exe" serve %*
