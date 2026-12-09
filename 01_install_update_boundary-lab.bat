@echo off
setlocal EnableExtensions DisableDelayedExpansion

if /i "%~1"=="/internal" goto INTERNAL_START

for %%I in ("%~dp0.") do set "ORIGINAL_BASE_DIR=%%~fI"
set "TEMP_SCRIPT=%TEMP%\boundary_lab_install_update_%RANDOM%_%RANDOM%.bat"
copy /y "%~f0" "%TEMP_SCRIPT%" >nul
if errorlevel 1 (
    echo ERROR: Could not create a temporary updater copy:
    echo   "%TEMP_SCRIPT%"
    echo.
    pause
    exit /b 1
)

rem Parse this entire block before the temporary updater can replace this file.
setlocal EnableDelayedExpansion
(
    call "!TEMP_SCRIPT!" /internal "!ORIGINAL_BASE_DIR!"
    set "RUN_EXIT=!ERRORLEVEL!"
    del /q "!TEMP_SCRIPT!" >nul 2>&1
    exit /b !RUN_EXIT!
)

:INTERNAL_START
cls
echo ============================================================
echo Boundary Lab install / update / repair
echo ============================================================
echo.

for %%I in ("%~2") do set "BASE_DIR=%%~fI"
set "PROJECT_DIR="
rem Fork-local: this script installs and updates the all-features development
rem build of Finnitio/boundary-lab, not JWSound's published releases.
set "REPO_URL=https://github.com/Finnitio/boundary-lab.git"
set "TARGET_BRANCH=integration/all-features"
rem all-features needs BEAT Engine's unreleased porous support. This commit on
rem Finnitio/BEAT_Engine feat/porous-jca reports 0.10.0, the version Boundary Lab
rem checks for. Later commits on that branch report 0.12.0 and no longer fit.
rem The source archive needs no Git. Remove this override once Boundary Lab pins
rem a BEAT release with porous support.
set "BEAT_ENGINE_REQUIREMENT=beat-engine @ https://github.com/Finnitio/BEAT_Engine/archive/1259ae7afc2a9b1842a7003bea8748e801791089.zip"
set "HAS_WINGET=0"
set "OPTIONAL_SOLVER_WARNING=0"

where winget >nul 2>&1
if not errorlevel 1 set "HAS_WINGET=1"

rem Prefer the checkout containing this script. Standalone copies install into
rem a boundary-lab child directory instead.
if exist "%BASE_DIR%\pyproject.toml" if exist "%BASE_DIR%\src\blab" goto PROJECT_HERE
set "PROJECT_DIR=%BASE_DIR%\boundary-lab"
goto PROJECT_LOCATED

:PROJECT_HERE
set "PROJECT_DIR=%BASE_DIR%"

:PROJECT_LOCATED
echo Boundary Lab project folder:
echo   %PROJECT_DIR%
echo.

if exist "%PROJECT_DIR%\.git" goto EXISTING_GIT_CHECKOUT
if exist "%PROJECT_DIR%\pyproject.toml" if exist "%PROJECT_DIR%\src\blab" goto SOURCE_ARCHIVE
if exist "%PROJECT_DIR%" goto PROJECT_COLLISION

echo No checkout was found. Boundary Lab will install the all-features development build.
echo.
call :ENSURE_GIT
if errorlevel 2 goto RERUN_REQUIRED
if errorlevel 1 goto FAILED

git clone --branch "%TARGET_BRANCH%" --single-branch "%REPO_URL%" "%PROJECT_DIR%"
if errorlevel 1 (
    echo.
    echo ERROR: Boundary Lab could not be cloned.
    goto FAILED
)
goto PROJECT_READY

:EXISTING_GIT_CHECKOUT
echo Existing Git checkout detected.
call :ASK_YN "Update to the latest all-features development build"
if /i not "%ANSWER%"=="Y" goto PROJECT_READY
call :UPDATE_BRANCH
if errorlevel 2 goto RERUN_REQUIRED
if errorlevel 1 goto FAILED
goto PROJECT_READY

:SOURCE_ARCHIVE
echo This is a source checkout without Git metadata.
echo Update checks are unavailable, but installation and repair can continue.
echo.
goto PROJECT_READY

:PROJECT_COLLISION
echo ERROR: The target folder exists but is not a Boundary Lab checkout:
echo   %PROJECT_DIR%
echo.
echo Move the folder or place this script inside a Boundary Lab checkout.
goto FAILED

:PROJECT_READY
if not exist "%PROJECT_DIR%\pyproject.toml" (
    echo ERROR: The Boundary Lab checkout is incomplete. pyproject.toml is missing.
    goto FAILED
)

cd /d "%PROJECT_DIR%"
if errorlevel 1 (
    echo ERROR: Could not enter the Boundary Lab project folder.
    goto FAILED
)

call :ENSURE_PYTHON
if errorlevel 2 goto RERUN_REQUIRED
if errorlevel 1 goto FAILED

echo Using Python:
echo   %PYTHON_CMD%
%PYTHON_CMD% --version
echo.

set "VENV_PY=%PROJECT_DIR%\.venv\Scripts\python.exe"
set "BLAB_EXE=%PROJECT_DIR%\.venv\Scripts\blab.exe"

if exist "%VENV_PY%" goto VALIDATE_VENV
echo Creating Python virtual environment...
%PYTHON_CMD% -m venv "%PROJECT_DIR%\.venv"
if errorlevel 1 (
    echo ERROR: Failed to create the Python virtual environment.
    goto FAILED
)
goto INSTALL_PYTHON_PACKAGES

:VALIDATE_VENV
"%VENV_PY%" -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" >nul 2>&1
if errorlevel 1 (
    echo ERROR: The existing .venv uses Python older than 3.11.
    echo Remove "%PROJECT_DIR%\.venv" and run this script again.
    goto FAILED
)
echo Existing Python virtual environment found.

:INSTALL_PYTHON_PACKAGES
echo.
echo Updating pip and installing / repairing Boundary Lab...
"%VENV_PY%" -m pip install --upgrade pip
if errorlevel 1 (
    echo ERROR: pip could not be updated.
    goto FAILED
)

"%VENV_PY%" -m pip install -e ".[gui]"
if errorlevel 1 (
    echo ERROR: Boundary Lab's Python packages could not be installed.
    goto FAILED
)

rem The editable install restores the pinned release engine, which lacks porous
rem support, so the porous build is reinstalled on every run.
echo.
echo Installing the BEAT Engine build with porous support...
"%VENV_PY%" -m pip install --no-deps --force-reinstall "%BEAT_ENGINE_REQUIREMENT%"
if errorlevel 1 (
    echo ERROR: The BEAT Engine build with porous support could not be installed.
    goto FAILED
)

"%VENV_PY%" -c "import json, importlib.metadata as m, beat_engine; from beat_engine.beat_contract import porous_mesh_edge_length_m; u = json.loads(m.distribution('beat-engine').read_text('direct_url.json') or '{}'); print('BEAT Engine', beat_engine.__version__, 'with porous support from', u.get('url', 'unknown'))"
if errorlevel 1 (
    echo ERROR: The installed BEAT Engine has no porous support.
    goto FAILED
)

"%VENV_PY%" -m pip check
if errorlevel 1 (
    echo ERROR: The Python environment contains incompatible packages.
    goto FAILED
)

if not exist "%BLAB_EXE%" (
    echo ERROR: The installation did not create "%BLAB_EXE%".
    goto FAILED
)

"%BLAB_EXE%" --help >nul 2>&1
if errorlevel 1 (
    echo ERROR: The Boundary Lab command-line entry point did not start correctly.
    goto FAILED
)

echo.
echo Python application setup completed successfully.
echo.
call :ASK_YN "Install or update the optional Julia-based BEAT Engine solvers"
if /i not "%ANSWER%"=="Y" goto OPTIONAL_SOLVERS_DONE

call :ENSURE_JULIA
if errorlevel 2 goto RERUN_REQUIRED
if errorlevel 1 goto OPTIONAL_SOLVER_FAILED

echo.
set "BEAT_PATH_FILE=%TEMP%\boundary_lab_beat_path_%RANDOM%_%RANDOM%.txt"
set "BEAT_CPU_PROJECT="
"%VENV_PY%" -c "from beat_engine import engine_paths; print(engine_paths('cpu').project)" > "%BEAT_PATH_FILE%"
if errorlevel 1 goto OPTIONAL_SOLVER_FAILED
set /p "BEAT_CPU_PROJECT=" < "%BEAT_PATH_FILE%"
if not defined BEAT_CPU_PROJECT goto OPTIONAL_SOLVER_FAILED
set "BEAT_CUDA_PROJECT="
"%VENV_PY%" -c "from beat_engine import engine_paths; print(engine_paths('cuda').project)" > "%BEAT_PATH_FILE%"
if errorlevel 1 goto OPTIONAL_SOLVER_FAILED
set /p "BEAT_CUDA_PROJECT=" < "%BEAT_PATH_FILE%"
if not defined BEAT_CUDA_PROJECT goto OPTIONAL_SOLVER_FAILED
set "BEAT_ROCM_PROJECT="
"%VENV_PY%" -c "from beat_engine import engine_paths; print(engine_paths('rocm').project)" > "%BEAT_PATH_FILE%"
if errorlevel 1 goto OPTIONAL_SOLVER_FAILED
set /p "BEAT_ROCM_PROJECT=" < "%BEAT_PATH_FILE%"
if not defined BEAT_ROCM_PROJECT goto OPTIONAL_SOLVER_FAILED
del /q "%BEAT_PATH_FILE%"

echo Installing / updating the BEAT Engine CPU environment...
julia --project="%BEAT_CPU_PROJECT%" -e "using Pkg; Pkg.instantiate(); Pkg.precompile()"
if errorlevel 1 (
    echo ERROR: The BEAT Engine CPU environment could not be prepared.
    goto OPTIONAL_SOLVER_FAILED
)

echo.
where nvidia-smi >nul 2>&1
if errorlevel 1 goto CUDA_NOT_DETECTED
echo An NVIDIA driver and GPU were detected.
call :ASK_YN "Install or update NVIDIA CUDA solver support"
goto CUDA_DECISION

:CUDA_NOT_DETECTED
echo No NVIDIA driver was detected. CUDA support is not required for CPU solving.
call :ASK_YN "Install the CUDA environment anyway"

:CUDA_DECISION
if /i not "%ANSWER%"=="Y" goto ROCM_SETUP

echo.
echo Installing / updating the BEAT Engine CUDA environment...
julia --project="%BEAT_CUDA_PROJECT%" -e "using Pkg; Pkg.instantiate(); Pkg.precompile()"
if errorlevel 1 (
    echo ERROR: The BEAT Engine CUDA environment could not be prepared.
    set "OPTIONAL_SOLVER_WARNING=1"
    goto ROCM_SETUP
)

where nvidia-smi >nul 2>&1
if errorlevel 1 goto ROCM_SETUP

echo.
echo Verifying CUDA access from Julia...
julia --project="%BEAT_CUDA_PROJECT%" -e "using CUDA; CUDA.functional() || error(\"CUDA is not functional\"); CUDA.versioninfo()"
if not errorlevel 1 goto ROCM_SETUP

echo.
echo WARNING: CUDA packages were installed, but the CUDA runtime check failed.
echo Boundary Lab and the CPU solvers can still be used.
echo.
set "OPTIONAL_SOLVER_WARNING=1"
pause
goto ROCM_SETUP

:ROCM_SETUP
echo.
echo Checking for an AMD ROCm SDK...
set "ROCM_ROOT="
set "ROCM_ROOT_FILE=%TEMP%\boundary_lab_rocm_root_%RANDOM%_%RANDOM%.txt"
if exist "%ROCM_ROOT_FILE%" del /q "%ROCM_ROOT_FILE%" >nul 2>&1
"%BLAB_EXE%" rocm detect --root-file "%ROCM_ROOT_FILE%"
if not errorlevel 1 goto ROCM_FOUND

if exist "%ROCM_ROOT_FILE%" del /q "%ROCM_ROOT_FILE%" >nul 2>&1
echo.
echo Boundary Lab can use AMD's installed Windows HIP SDK or a portable
echo TheRock SDK directory. Installing an AMD SDK itself requires accepting
echo AMD's license and may require administrator access.
echo.
call :ASK_YN "Configure a custom existing ROCm SDK directory"
if /i not "%ANSWER%"=="Y" goto ROCM_NOT_CONFIGURED

set "ROCM_INPUT="
set /p "ROCM_INPUT=ROCm SDK root, without surrounding quotes: "
if not defined ROCM_INPUT goto ROCM_NOT_CONFIGURED
echo.
"%BLAB_EXE%" rocm configure "%ROCM_INPUT%"
if errorlevel 1 (
    set "OPTIONAL_SOLVER_WARNING=1"
    echo.
    pause
    goto OPTIONAL_SOLVERS_DONE
)

"%BLAB_EXE%" rocm detect --root-file "%ROCM_ROOT_FILE%"
if errorlevel 1 (
    set "OPTIONAL_SOLVER_WARNING=1"
    goto OPTIONAL_SOLVERS_DONE
)

:ROCM_FOUND
if not exist "%ROCM_ROOT_FILE%" (
    echo ERROR: ROCm detection did not return an SDK path.
    set "OPTIONAL_SOLVER_WARNING=1"
    goto OPTIONAL_SOLVERS_DONE
)
set /p "ROCM_ROOT=" < "%ROCM_ROOT_FILE%"
del /q "%ROCM_ROOT_FILE%" >nul 2>&1
if not defined ROCM_ROOT (
    echo ERROR: ROCm detection returned an empty SDK path.
    set "OPTIONAL_SOLVER_WARNING=1"
    goto OPTIONAL_SOLVERS_DONE
)

echo.
echo Valid ROCm SDK detected:
echo   %ROCM_ROOT%
call :ASK_YN "Install or update AMD ROCm solver support"
if /i not "%ANSWER%"=="Y" goto OPTIONAL_SOLVERS_DONE

set "BLAB_ROCM_PATH=%ROCM_ROOT%"
echo.
echo Installing / updating the BEAT Engine ROCm environment...
julia --project="%BEAT_ROCM_PROJECT%" -e "using Pkg; Pkg.instantiate(); Pkg.precompile()"
if errorlevel 1 (
    echo ERROR: The BEAT Engine ROCm environment could not be prepared.
    set "OPTIONAL_SOLVER_WARNING=1"
    goto OPTIONAL_SOLVERS_DONE
)

echo.
echo Verifying ROCm access from Julia...
julia --project="%BEAT_ROCM_PROJECT%" -e "using AMDGPU; AMDGPU.functional() || error(\"ROCm is not functional\"); AMDGPU.functional(:rocblas) || error(\"rocBLAS is not functional\"); AMDGPU.functional(:rocsolver) || error(\"rocSOLVER is not functional\"); AMDGPU.versioninfo()"
if not errorlevel 1 goto OPTIONAL_SOLVERS_DONE

echo.
echo WARNING: ROCm packages were installed, but the ROCm runtime check failed.
echo Boundary Lab and the CPU solvers can still be used. Confirm that the GPU
echo is supported by AMD's Windows HIP SDK and review the ROCm setup guide.
echo.
set "OPTIONAL_SOLVER_WARNING=1"
pause
goto OPTIONAL_SOLVERS_DONE

:ROCM_NOT_CONFIGURED
echo.
echo ROCm setup was skipped. Installation instructions:
echo   https://rocm.docs.amd.com/projects/install-on-windows/en/latest/
goto OPTIONAL_SOLVERS_DONE

:OPTIONAL_SOLVER_FAILED
set "OPTIONAL_SOLVER_WARNING=1"
echo.
echo WARNING: Optional Julia solver setup did not complete.
echo The Boundary Lab application is installed. Solving requires a configured
echo BEAT Engine Julia environment; no Bempp fallback is available.
echo Run this script again when you are ready to retry the optional setup.
echo.

:OPTIONAL_SOLVERS_DONE
set "LAUNCHER=%PROJECT_DIR%\02_start_boundary_lab.bat"
if not exist "%LAUNCHER%" (
    echo ERROR: The Boundary Lab launcher is missing:
    echo   %LAUNCHER%
    goto FAILED
)

echo.
echo ============================================================
if "%OPTIONAL_SOLVER_WARNING%"=="1" (
    echo Boundary Lab is ready; optional solver setup needs attention.
) else (
    echo Boundary Lab installation / update completed successfully.
)
echo ============================================================
echo.
echo Start Boundary Lab with:
echo   %LAUNCHER%
echo.
pause
exit /b 0

:RERUN_REQUIRED
echo.
echo A prerequisite was installed. Close this window and run this script again
echo so Windows can refresh the available commands.
echo.
pause
exit /b 0

:FAILED
echo.
echo Boundary Lab installation / update did not complete.
echo Review the error above, then run this script again.
echo.
pause
exit /b 1

:ASK_YN
set "ANSWER=N"
set "RESPONSE="
setlocal EnableDelayedExpansion
set "RESULT=N"
set /p "RESPONSE=%~1? [y/N]: "
if /i "!RESPONSE!"=="Y" set "RESULT=Y"
if /i "!RESPONSE!"=="YES" set "RESULT=Y"
endlocal & set "ANSWER=%RESULT%"
echo.
exit /b 0

:ENSURE_GIT
where git >nul 2>&1
if not errorlevel 1 exit /b 0
echo Git is required to download or update Boundary Lab.
if not "%HAS_WINGET%"=="1" (
    echo Install Git for Windows, then run this script again.
    exit /b 1
)
call :ASK_YN "Install Git for Windows with winget"
if /i not "%ANSWER%"=="Y" exit /b 1
winget install --id Git.Git --exact --accept-package-agreements --accept-source-agreements
if errorlevel 1 (
    echo ERROR: winget could not install Git.
    exit /b 1
)
exit /b 2

:ENSURE_PYTHON
set "PYTHON_CMD="
py -3 -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" >nul 2>&1
if not errorlevel 1 set "PYTHON_CMD=py -3"
if defined PYTHON_CMD exit /b 0

python -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" >nul 2>&1
if not errorlevel 1 set "PYTHON_CMD=python"
if defined PYTHON_CMD exit /b 0

python3 -c "import sys; raise SystemExit(0 if sys.version_info >= (3, 11) else 1)" >nul 2>&1
if not errorlevel 1 set "PYTHON_CMD=python3"
if defined PYTHON_CMD exit /b 0

echo Python 3.11 or newer was not found.
if not "%HAS_WINGET%"=="1" (
    echo Install Python 3.11 or newer, then run this script again.
    exit /b 1
)
call :ASK_YN "Install Python 3.11 with winget"
if /i not "%ANSWER%"=="Y" exit /b 1
winget install --id Python.Python.3.11 --exact --accept-package-agreements --accept-source-agreements
if errorlevel 1 (
    echo ERROR: winget could not install Python.
    exit /b 1
)
exit /b 2

:ENSURE_JULIA
julia --version >nul 2>&1
if not errorlevel 1 (
    julia --version
    exit /b 0
)
echo Julia was not found.
if not "%HAS_WINGET%"=="1" (
    echo Install Julia and make it available on PATH, then run this script again.
    exit /b 1
)
call :ASK_YN "Install Julia with winget"
if /i not "%ANSWER%"=="Y" exit /b 1
winget install --id 9NJNWW8PVKMN --exact --source msstore --accept-package-agreements --accept-source-agreements
if errorlevel 1 (
    echo ERROR: winget could not install Julia.
    exit /b 1
)
exit /b 2

rem Updates follow the fork's all-features branch by fast-forward only.
:UPDATE_BRANCH
call :ENSURE_GIT
if errorlevel 2 exit /b 2
if errorlevel 1 exit /b 1

pushd "%PROJECT_DIR%"
if errorlevel 1 exit /b 1
set "CURRENT_BRANCH="
for /f "delims=" %%B in ('git branch --show-current 2^>nul') do set "CURRENT_BRANCH=%%B"
if not defined CURRENT_BRANCH goto UPDATE_WRONG_BRANCH
if not "%CURRENT_BRANCH%"=="%TARGET_BRANCH%" goto UPDATE_WRONG_BRANCH

git diff --quiet
if errorlevel 1 goto UPDATE_DIRTY
git diff --cached --quiet
if errorlevel 1 goto UPDATE_DIRTY

rem Fetch explicitly from the fork, without changing origin.
git fetch "%REPO_URL%" "+refs/heads/%TARGET_BRANCH%:refs/remotes/blab-update/all-features"
if errorlevel 1 goto UPDATE_FAILED
rem Refuse to strand commits that are not on the published branch.
git merge-base --is-ancestor HEAD refs/remotes/blab-update/all-features
if errorlevel 1 goto UPDATE_LOCAL_COMMITS

echo Updating to the latest all-features development build...
git merge --ff-only refs/remotes/blab-update/all-features
if errorlevel 1 goto UPDATE_FAILED
popd
echo.
exit /b 0

:UPDATE_WRONG_BRANCH
echo ERROR: Automatic updates require a checkout on %TARGET_BRANCH%.
echo Other branches must be managed manually. Decline the update to repair in place.
echo To move a clean checkout, such as main or a release tag, onto this build:
echo   git fetch %REPO_URL% %TARGET_BRANCH%
echo   git switch -c %TARGET_BRANCH% FETCH_HEAD
popd
exit /b 1

:UPDATE_LOCAL_COMMITS
echo ERROR: This checkout contains commits that are not on the published
echo %TARGET_BRANCH% branch. No update was attempted.
echo Push or move that work, or decline the update to repair in place.
popd
exit /b 1

:UPDATE_DIRTY
echo ERROR: Tracked files contain local changes. The update was not attempted.
echo Commit or restore those changes, or decline the update to repair in place.
popd
exit /b 1

:UPDATE_FAILED
echo ERROR: Git could not update to the all-features development build. No reset was attempted.
popd
exit /b 1
