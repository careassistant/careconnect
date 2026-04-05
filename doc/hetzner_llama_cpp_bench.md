================================================
 llama.cpp Benchmark - Qwen 2.5 7B Q4_K_M
 Sun Apr  5 03:18:23 AM UTC 2026
================================================

--- System Info ---
CPU:     Neoverse-N1 NotSpecified CPU @ 2.0GHz
Cores:   8
RAM:     15Gi
RAM free:14Gi

Model:   3.8G — /opt/models/qwen2.5-7b-instruct-q4_k_m-00001-of-00002.gguf

================================================
 TEST 1: Thread Count Sweep (find optimal -t)
================================================
Testing threads: 1, 2, 4, 6, 8 (your vCPU count)

  Threads=1 ... tok/s = 0.001378
  Threads=2 ... tok/s = 0.009846
  Threads=4 ... tok/s = 0.045561
  Threads=6 ... tok/s = 0.060867
  Threads=8 ... tok/s = 0.047560

================================================
 TEST 2: Context Length Impact
================================================
Testing how context size affects speed (using 8 threads)

  Context=512 ... tok/s = 0.181112
  Context=1024 ... tok/s = 0.123398
  Context=2048 ... tok/s = 0.108367
  Context=4096 ... tok/s = 0.190333

================================================
 TEST 3: Full Benchmark Table (markdown output)
================================================

| model                          |       size |     params | backend    | threads |            test |                  t/s |
| ------------------------------ | ---------: | ---------: | ---------- | ------: | --------------: | -------------------: |
| qwen2 7B Q4_K - Medium         |   4.36 GiB |     7.62 B | CPU        |       8 |           pp128 |         33.93 ± 0.47 |
| qwen2 7B Q4_K - Medium         |   4.36 GiB |     7.62 B | CPU        |       8 |           pp512 |         32.60 ± 0.22 |
| qwen2 7B Q4_K - Medium         |   4.36 GiB |     7.62 B | CPU        |       8 |           tg128 |         11.64 ± 0.11 |
| qwen2 7B Q4_K - Medium         |   4.36 GiB |     7.62 B | CPU        |       8 |           tg256 |         11.61 ± 0.06 |

build: c08d28d08 (8667)

================================================
 TEST 4: Agent Simulation (short prompt/response)
================================================
Simulating real agent workload: 128 token prompt, 64 token response

| model                          |       size |     params | backend    | threads |            test |                  t/s |
| ------------------------------ | ---------: | ---------: | ---------- | ------: | --------------: | -------------------: |
| qwen2 7B Q4_K - Medium         |   4.36 GiB |     7.62 B | CPU        |       8 |           pp128 |         32.67 ± 0.31 |
| qwen2 7B Q4_K - Medium         |   4.36 GiB |     7.62 B | CPU        |       8 |            tg64 |         11.74 ± 0.14 |

build: c08d28d08 (8667)

================================================
 RAM Usage After Loading Model
================================================
               total        used        free      shared  buff/cache   available
Mem:            15Gi       459Mi       8.4Gi       5.0Mi       6.7Gi        14Gi
Swap:             0B          0B          0B

  (Model loaded size: ~4.4GB)
  (Remaining free RAM should be ~10GB+)

================================================
 Benchmark Complete!
================================================

 Key metrics to note:
   pp = prompt processing (t/s) — how fast it reads input
   tg = text generation (t/s)   — how fast it writes output

 For your multi-agent use case, TG (text generation)
 is the most important number.

 Share your tg results to tune further!
