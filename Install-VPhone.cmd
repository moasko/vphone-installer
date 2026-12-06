@echo off
rem Double-cliquez ce fichier pour lancer l'assistant d'installation de l'iPhone virtuel.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0installer\VPhoneInstaller.ps1" %*
