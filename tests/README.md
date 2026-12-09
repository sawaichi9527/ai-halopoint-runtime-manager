# tests/

```bash
./tests/lint.sh
```

不需要 GPU 或 docker，可在任何 Linux／Git Bash 上跑：

1. `bash -n` 檢查所有腳本語法
2. 有 `shellcheck` 就一起跑
3. `runtimes.d/*.conf` 必填欄位與數值格式
4. `models.lock` 格式
5. 檔案是否含 CRLF
6. `config/halopoint.env` 是否被誤加入 git

需要主機的驗證（`halopoint doctor`、`smoke`、`bench`）不在這裡，於 Halo 主機上執行。
