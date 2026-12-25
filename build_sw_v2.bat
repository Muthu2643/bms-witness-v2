@echo off
call C:\AMDDesignTools\2026.2\Vitis\settings64.bat
C:\AMDDesignTools\2026.2\Vitis\bin\vitis.bat -s "%~dp0build_sw_v2.py"
