# What others have made

Nothing of this lies in the repo, except one patch and the notices. On the Mac `mac/setup.sh` gets what the voice needs from where its makers put it, always the same version, and checks it by its SHA-256 (`mac/scripts/models.sh`, `mac/voice/scripts/build-engine.sh`). Without the voice (`--no-voice`) the Mac app needs none of it. On Windows `dotnet` gets the NuGet packages pinned in `windows/*/*.csproj`.

## In the voice of the Mac app

| | What for | Licence | May it be passed on? |
|---|---|---|---|
| [Parakeet](https://huggingface.co/nvidia/parakeet-unified-en-0.6b) (unified, English, 0.6B) by NVIDIA, [as GGUF](https://huggingface.co/handy-computer/parakeet-unified-en-0.6b-gguf) by handy-computer | hears words | [NVIDIA Open Model License](https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/) | yes, with the agreement and its notice. We don't: each Mac downloads it |
| [Cohere Transcribe 2.0](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) by Cohere Labs, [as GGUF](https://huggingface.co/handy-computer/cohere-transcribe-2.0-gguf) by handy-computer | reads finished sentences once more | Apache-2.0 | yes, with the licence. We don't: each Mac downloads it |
| [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) by NVIDIA, [as GGUF](https://huggingface.co/handy-computer/Nemotron-3-Diarization-gguf) by handy-computer | tells people apart | [OpenMDW-1.1](https://openmdw.ai/license/1-1/) | yes, with the licence. We don't: each Mac downloads it |
| [Phonon 31M, English](https://huggingface.co/gradium/phonon-31m-en) and [its voices](https://huggingface.co/gradium/phonon-voices) by Gradium. The larger Phonon models have another licence and aren't used | speaks | Apache-2.0 | yes, with the licence. We don't: each Mac downloads it |
| [xn-ptts](https://github.com/gradium-ai/xn-ptts) 0.10.0 by Gradium | runs Phonon | MIT or Apache-2.0 | yes |
| [PS4](https://huggingface.co/TaurenMountain/PS4) by TaurenMountain | separates people who talk at once | Apache-2.0, by its model card | yes, with the licence and what was changed. We do: converted to Core ML, in the release [models-1](https://github.com/Ibrahem-al/understudy/releases/tag/models-1) of this repo |
| [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) 0.6.0, and in it [ggml](https://github.com/ggml-org/ggml), [miniz](https://github.com/richgel999/miniz) and [Silero VAD](https://github.com/snakers4/silero-vad) | runs Parakeet, Cohere Transcribe and Nemotron | MIT | yes, with the notices. Our patch for it is in `mac/voice/VoiceEngine/Vendor` |

A built app has the notices and licence texts inside: [ThirdPartyNotices.txt](../mac/voice/Resources/ThirdPartyNotices.txt). Whoever passes on a built app with its voice passes on these models too, and has to keep that file.

How PS4 was converted: `mac/voice/tools/convert-ps4.py`.

## In the Windows app

| | What for | Licence | May it be passed on? |
|---|---|---|---|
| [Microsoft.Web.WebView2](https://www.nuget.org/packages/Microsoft.Web.WebView2) 1.0.4443.33 by Microsoft | hidden web pages | BSD-3-Clause | yes, with the licence and its NOTICE.txt |
| [PdfPig](https://github.com/UglyToad/PdfPig) 0.1.16 by UglyToad | reads PDFs from hidden pages | Apache-2.0 | yes, with the licence and notice |

## Only to build and test it

- Mac: CMake (BSD-3-Clause) and Ninja (Apache-2.0), from PyPI into a folder that is deleted afterwards.
- Windows: [CsWin32](https://github.com/microsoft/CsWin32) 0.3.382 (MIT, build-time code generation only), and for the tests [xunit](https://xunit.net) 2.9.3 (Apache-2.0), [xunit.runner.visualstudio](https://www.nuget.org/packages/xunit.runner.visualstudio) 3.1.4 (Apache-2.0) and [Microsoft.NET.Test.Sdk](https://www.nuget.org/packages/Microsoft.NET.Test.Sdk) 17.14.1 (MIT).

## Online

Tasks go to [Claude](https://platform.claude.com) by Anthropic, with your own key and under [its terms](https://www.anthropic.com/legal). See [PRIVACY.md](PRIVACY.md).
