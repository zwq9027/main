$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$dev = 'C:\Program Files\Huawei\DevEco Studio'
$sdk = Join-Path $dev 'sdk\default\openharmony\native'
$cmakeBin = Join-Path $sdk 'build-tools\cmake\bin'
$cmake = Join-Path $cmakeBin 'cmake.exe'
$toolchain = Join-Path $sdk 'build\cmake\ohos.toolchain.cmake'
$src = 'C:\Users\zwq90\wpr\sdl2-2.32.10-ohos-src'
$build = 'C:\Users\zwq90\wpr\sdl2-ohos-build'

if (-not (Test-Path $src)) { throw "SDL2 source missing: $src" }
if (-not (Test-Path $toolchain)) { throw "OHOS toolchain missing: $toolchain" }
if (Test-Path $build) { Remove-Item $build -Recurse -Force }
New-Item -ItemType Directory -Path $build | Out-Null
$env:PATH = "$cmakeBin;$env:PATH"

$cmakeArgs = @(
    '-S', $src,
    '-B', $build,
    '-G', 'Ninja',
    "-DCMAKE_TOOLCHAIN_FILE=$toolchain",
    '-DOHOS_ARCH=arm64-v8a',
    '-DOHOS_PLATFORM=OHOS',
    '-DOHOS_STL=c++_shared',
    '-DCMAKE_BUILD_TYPE=Release',
    '-DUNIX=ON',
    '-DSDL_SHARED=ON',
    '-DSDL_STATIC=OFF',
    '-DSDL_TEST=OFF',
    '-DSDL_TESTS=OFF',
    '-DSDL_OHAUDIO=ON',
    '-DSDL_NATIVEWINDOW=ON',
    '-DSDL_OPENGL=OFF',
    '-DSDL_OPENGLES=ON',
    '-DSDL_VULKAN=OFF',
    '-DSDL_DUMMYAUDIO=ON',
    '-DSDL_DUMMYVIDEO=ON',
    '-DSDL_OFFSCREEN=ON',
    '-DSDL_HIDAPI=OFF',
    '-DSDL_ALSA=OFF',
    '-DSDL_ARTS=OFF',
    '-DSDL_DIRECTFB=OFF',
    '-DSDL_ESD=OFF',
    '-DSDL_FUSIONSOUND=OFF',
    '-DSDL_JACK=OFF',
    '-DSDL_KMSDRM=OFF',
    '-DSDL_LIBUDEV=OFF',
    '-DSDL_NAS=OFF',
    '-DSDL_PIPEWIRE=OFF',
    '-DSDL_PULSEAUDIO=OFF',
    '-DSDL_RPI=OFF',
    '-DSDL_SNDIO=OFF',
    '-DSDL_VIVANTE=OFF',
    '-DSDL_WAYLAND=OFF',
    '-DSDL_X11=OFF',
    '-DSDL_UNVERSIONED_SHARED=ON',
    '-DCMAKE_BUILD_RPATH_USE_ORIGIN=ON',
    '-DCMAKE_SHARED_LIBRARY_SONAME_C_FLAG=-Wl,-soname,',
    '-DCMAKE_SHARED_LIBRARY_SONAME_CXX_FLAG=-Wl,-soname,',
    '-DCMAKE_SHARED_LIBRARY_RUNTIME_C_FLAG=-Wl,-rpath,',
    '-DCMAKE_SHARED_LIBRARY_RUNTIME_CXX_FLAG=-Wl,-rpath,',
    '-DCMAKE_SHARED_LIBRARY_RUNTIME_C_FLAG_SEP=:',
    '-DCMAKE_SHARED_LIBRARY_RUNTIME_CXX_FLAG_SEP=:',
    '-DCMAKE_SHARED_LIBRARY_RPATH_LINK_C_FLAG=-Wl,-rpath-link,',
    '-DCMAKE_SHARED_LIBRARY_RPATH_LINK_CXX_FLAG=-Wl,-rpath-link,'
)

& $cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "SDL2 cmake configure failed: $LASTEXITCODE" }

& $cmake --build $build --parallel 4
if ($LASTEXITCODE -ne 0) { throw "SDL2 cmake build failed: $LASTEXITCODE" }

Write-Output '--- built SDL2 libraries ---'
Get-ChildItem $build -Recurse -File -Include 'libSDL2*.so*' | ForEach-Object {
    Write-Output "$($_.FullName)  $($_.Length)"
}
