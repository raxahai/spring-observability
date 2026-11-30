#!/bin/bash

for i in $(seq 1 90); do
  port=$((9001 + i % 3))
  curl -s -o /dev/null -X POST localhost:$port/order/place
done
