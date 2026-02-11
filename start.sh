#!/usr/bin/env bash
# Start Exmc Live Inference — streaming MCMC in the browser
#
# Usage:
#   ./start.sh          # start on port 4000
#   ./start.sh iex      # start with IEx shell attached
#
# Then visit http://localhost:4000

set -e
cd "$(dirname "$0")"

# XLA needs this for models using lgamma (Exponential, Gamma distributions)
export XLA_FLAGS="${XLA_FLAGS:---xla_gpu_cuda_data_dir=/usr/lib/nvidia-cuda-toolkit}"

# First-time setup if deps are missing
if [ ! -d deps/phoenix ]; then
  echo "First run — installing dependencies..."
  mix setup
fi

if [ "$1" = "iex" ]; then
  exec iex -S mix phx.server
else
  exec mix phx.server
fi
