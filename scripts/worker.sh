#!/usr/bin/env bash
# Worker: join the cluster using the command published by the master
set -euxo pipefail
bash /vagrant/join.sh --node-name="$(hostname)"
