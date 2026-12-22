$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$dev = 'C:\Program Files\Huawei\DevEco Studio'
$sdk = Join-Path $dev 'sdk\default\openharmony\native'
$cmakeBin = Join-Path $sdk 'build-tools\cmake\bin'
$cmake = Join-Path $cmakeBin 'cmake.exe'
$toolchain = Join-Path $sdk 'build\cmake\ohos.toolchain.cmake'
$src = 'C:\Users\zwq90\wpr\fna-native-ohos-src'
$build = 'C:\Users\zwq90\wpr\fna-native-ohos-build'

if (-not (Test-Path $src)) { throw "FNA native source missing: $src" }
if (-not (Test-Path 'C:\Users\zwq90\wpr\sdl2-ohos-prefix\lib\libSDL2.so')) {
    throw 'SDL2 OHOS prefix missing; build/install SDL2 first'
}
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
    '-DBUILD_SHARED_LIBS=ON',
    '-DUSE_CUBEB_FOR_AUDIO=OFF',
    '-DCMAKE_SKIP_RPATH=ON',
    '-DSDL2_INCLUDE_DIRS=C:/Users/zwq90/wpr/sdl2-ohos-prefix/include/SDL2',
    '-DSDL2_LIBRARIES=C:/Users/zwq90/wpr/sdl2-ohos-prefix/lib/libSDL2.so'
)

& $cmake @cmakeArgs
if ($LASTEXITCODE -ne 0) { throw "FNA native cmake configure failed: $LASTEXITCODE" }

& $cmake --build $build --parallel 4
if ($LASTEXITCODE -ne 0) { throw "FNA native cmake build failed: $LASTEXITCODE" }

Write-Output '--- built FNA native libraries ---'
Get-ChildItem $build -Recurse -File -Include 'libFNA3D*.so*','libFAudio*.so*','libtheorafile*.so*' | ForEach-Object {
    Write-Output "$($_.FullName)  $($_.Length)"
}
