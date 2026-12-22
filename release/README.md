# nllb.cpp Windows x64 builds

This fork adds Windows packaging for [nllb.cpp at 7a2f48a](https://github.com/Jaydeep505/nllb.cpp/tree/7a2f48a6b513f28010bd58cde3c57d71cda1ed2d) and its [ggml submodule at ffa4e8b](https://github.com/ggml-org/ggml/tree/ffa4e8b80930029a35991f94e7c8a93cd67730ab). The ZIP has five Vulkan runtime files at the root and four CPU-only runtime files in `cpu/`. Find the quantizer under `cpu/bin` in the build work directory.

## Build on Windows

Use Visual Studio 2022 with x64 MSVC 14.44 and Windows SDK 10.0.26100.0, and 7-Zip. Run this from the repository root in PowerShell.

```powershell
.\release\build.cmd -BuildTag vrct-7a2f48a-r1 -Work .\work-r1 -Cache .\_build\cache -Out .\dist
```

Use a new work directory for each run. Sequential builds can reuse the download cache. The script checks the SHA-256 of the source archives, CMake 3.31.6, Ninja 1.12.1, Vulkan SDK 1.4.370.0, SPIRV-Headers and third-party notices listed in [pins.json](pins.json). It extracts the required SDK files from the installer as data. The build enables CMake's CMP0091 policy and uses the static MSVC CRT, disables OpenMP and sets a short EP_BASE for the Vulkan shader generator.

The ZIP contains the Windows runtime files and `licenses/` at its root. The adjacent `.zip.sha256` contains the ZIP digest. Vulkan requires a Vulkan loader and compatible driver. The CPU build requires AVX2 and runs without the Vulkan loader. To avoid slower translations when other apps are busy, set `--threads` to the number of cores you can spare, for example `--threads 4`.

## Release workflow

Set the distribution branch as the default branch before enabling Actions on a new fork. Upstream CI remains available in the upstream repository. A manual workflow run produces a review artifact. In the designated fork, a version tag also creates a draft GitHub release with both files. Review both assets before publishing the draft. Increment the `r` number for a new build of the same upstream revision.
