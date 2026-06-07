---

# LLAMA CPP

```sh
llama-server -hf ggml-org/gemma-3-1b-it-GGUF
```

## Download Qwen/Qwen2.5-14B-Instruct-GGUF q8_0

```sh
mkdir -p ~/.cache/models/qwen2.5-14b && cd ~/.cache/models/qwen2.5-14b
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00001-of-00004.gguf"
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00002-of-00004.gguf"
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00003-of-00004.gguf"
curl -L -O "https://huggingface.co/Qwen/Qwen2.5-14B-Instruct-GGUF/resolve/main/qwen2.5-14b-instruct-q8_0-00004-of-00004.gguf"
```

> with 64k context size q8_0
```sh
llama-server \
  --model ~/.cache/models/qwen2.5-14b/qwen2.5-14b-instruct-q8_0-00001-of-00004.gguf \
  --alias qwen2.5-14b \
  --port 8080 \
  --ctx-size 65536 \
  --n-gpu-layers 99 \
  --flash-attn on \
  --threads 8
```

> with 8k context size q8_0
```sh
llama-server \
  --model ~/.cache/models/qwen2.5-14b/qwen2.5-14b-instruct-q8_0-00001-of-00004.gguf \
  --alias qwen2.5-14b \
  --port 8080 \
  --ctx-size 8192 \
  --n-gpu-layers 99 \
  --flash-attn on \
  --threads 8 \
  --cache-type-k q8_0 \
  --cache-type-v q8_0 \
  --batch-size 4096 \
  --ubatch-size 512 \
  --jinja
```

>
```sh
hf download bartowski/Qwen2.5-14B-Instruct-GGUF \
  --include "Qwen2.5-14B-Instruct-Q4_K_M.gguf" \
  --local-dir ./qwen2.5-14b/

llama-server \
  --model ./qwen2.5-14b/Qwen2.5-14B-Instruct-Q4_K_M.gguf \
  --host 0.0.0.0 \
  --port 8080 \
  -ngl 99 \
  --flash-attn \
  --jinja \
  --ctx-size 8192
```

### LLAMA CPP vs Mistral AI

### Mistrail AI throughput

> ⏺ Mistral API (mistral-medium-2505) is a cloud API, so speed depends on their infrastructure:
>

|                            | Speed         |
|----------------------------|---------------|
| Typical throughput         | 80–150 tok/s  |
| Time to first token (TTFT) | 300–800ms    |
>
>   For your 439 output tokens:
>   - ~3–5s total vs ~17s local
>
>   Much faster than your local q8_0 (~25 tok/s), and no GPU required on your end.
>
>   The tradeoff is network latency and per-token cost — but for a care connect assistant handling customer records, the Mistral API is the practical production choice.

### Conclusion

> ⏺ For Qwen2.5-14B q8_0 (~15GB weights) the bottleneck shifts to GPU memory bandwidth + VRAM must fit the model:                                                                                       07:22:11 [58/960]
>

| GPU          | VRAM | Memory BW  | Est. tok/s | Fits model? |
|--------------|------|------------|------------|-------------|
| RTX 4000 Ada | 20GB | 192 GB/s   | 12 tok/s   | barely      |
| RTX 3090     | 24GB | 936 GB/s   | 62 tok/s   | yes         |
| RTX 4090     | 24GB | 1,008 GB/s | 67 tok/s   | yes         |
| A100 80GB    | 80GB | 2,000 GB/s | 133 tok/s  | yes         |
| H100 PCIe    | 80GB | 2,000 GB/s | 133 tok/s  | yes         |
| H100 SXM     | 80GB | 3,350 GB/s | 220 tok/s  | yes         |
>
>   To hit 80–150 tok/s → you need an A100 or H100
>
>   Cloud rental cost (RunPod/Lambda Labs):
>

| GPU       | tok/s | Hourly   | Monthly (24/7) |
|-----------|-------|----------|----------------|
| RTX 4090  | 67    | $0.50/hr | $360           |
| A100 80GB | 133   | $1.50/hr | $1,080         |
| H100      | 220   | $2.50/hr | $1,800         |
>
>   Summary:
>
>   - RTX 4090 gets you close (~67 tok/s) at reasonable cost
>   - A100/H100 hits the target but expensive
>   - Mistral API at ~$18/mo still wins by a massive margin
