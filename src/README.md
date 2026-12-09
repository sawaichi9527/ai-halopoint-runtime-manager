# src/

目前沒有原始碼。

這個目錄保留給「需要 pin 上游版本」的引擎 adapter 或 patch，用法對照
`ai-gb10-cluster-runtime-manager` 的 `src/`：當某個 runtime 需要固定一份上游
原始碼／patch 才能重現時，放 `<引擎>/` 進來，並在 `runtimes.d/` 增加對應 profile。

現階段 Gufo 只用官方 OCI 映像（`ghcr.io/gufo-org/toolboxes/gufo-runtime:0.41.0`），
不需要 vendored source。未來若改跑 SGLang 或自建映像，再從這裡開始。
