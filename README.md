# spring-observability

A practice Spring Boot service for exploring the three pillars of observability —
**metrics**, **logs**, and **traces** — and wiring them into Grafana.

## Status

| Pillar  | Stack                                      | Status        |
|---------|---------------------------------------------|---------------|
| Metrics | Micrometer → Prometheus → Grafana          | Implemented   |
| Logs    | SLF4J/Logback → fluent-bit → Loki → Grafana | Implemented   |
| Traces  | Micrometer Tracing (OTel bridge) → Tempo/Zipkin → Grafana | Not yet added |

## Metrics stack (implemented)

**App → Prometheus → Grafana**

1. **App**: Spring Boot exposes metrics via `spring-boot-starter-actuator` +
   `micrometer-registry-prometheus`. `@Timed` methods are measured through the
   `TimedAspect` bean in `MeterConfig`, and custom `Counter`/`Gauge` metrics are
   registered directly against the `MeterRegistry` (see `OrderController`).
   Metrics are exposed at `/actuator/prometheus` on port `9001`
   (`src/main/resources/application.yaml`).
2. **Prometheus**: scrapes that endpoint on a 15s interval
   (`prometheus.yml`, job `spring-observability`,
   target `host.docker.internal:9001`).
3. **Grafana**: add Prometheus as a data source and build dashboards on top of
   the scraped series (`orders.placed`, `orders.failed`, `orders.in.progress`,
   `order.time`, plus standard JVM/HTTP metrics).

### Running locally

```bash
./mvnw spring-boot:run
```

Run Prometheus pointed at `prometheus.yml` (adjust the target if not running
Prometheus in Docker on macOS/Windows, where `host.docker.internal` resolves
to the host):

```bash
docker run --rm -p 9090:9090 \
  -v "$(pwd)/prometheus.yml:/etc/prometheus/prometheus.yml" \
  prom/prometheus
```

Then run Grafana and point it at `http://host.docker.internal:9090` (or your
Prometheus container's address) as a Prometheus data source:

```bash
docker run --rm -p 3000:3000 grafana/grafana
```

Grafana will be at `http://localhost:3000` (default login `admin`/`admin`).

## Logs stack (implemented)

**App → fluent-bit → Loki → Grafana**

1. **App**: `logging.structured.format.console: logstash`
   (`src/main/resources/application.yaml`) makes the app emit structured JSON
   log lines (see the `logger.info(...)` calls in `OrderController`). To
   simulate multiple nodes, run several instances on different ports and
   redirect each one's stdout to its own file under `logs/`, e.g.:

   ```bash
   SERVER_PORT=9002 ./mvnw spring-boot:run > logs/node-1.log 2>&1 &
   SERVER_PORT=9003 ./mvnw spring-boot:run > logs/node-2.log 2>&1 &
   SERVER_PORT=9004 ./mvnw spring-boot:run > logs/node-3.log 2>&1 &
   ```

   `concurrent_requests.sh` then round-robins requests across those three
   ports to generate traffic/logs for all nodes.

2. **fluent-bit**: tails `logs/*.log`, parses each line as JSON, and forwards
   it to Loki (`fluent-bit/fluent-bit.conf`). It runs as a container on the
   same Docker network as Loki, with `logs/` bind-mounted to `/logs` and
   `fluent-bit.conf` bind-mounted to `/fluent-bit/etc/fluent-bit.conf`.
3. **Loki**: receives log streams from fluent-bit and stores them, labeled by
   `job=spring-observability` and per-node `node`/`level` labels.
4. **Grafana**: add Loki as a data source (`http://loki:3100` from inside the
   `obs` network) to query and correlate logs with the metrics dashboards
   above.

### Running the logs stack locally

Create a shared Docker network so Loki, fluent-bit, and Grafana can reach
each other by container name:

```bash
docker network create obs
```

Run Loki with its default config:

```bash
docker run --rm -d --name loki --network obs -p 3100:3100 grafana/loki
```

Run fluent-bit, mounting its config and the app's log directory:

```bash
docker run --rm -d --name fluent-bit --network obs \
  -v "$(pwd)/fluent-bit/fluent-bit.conf:/fluent-bit/etc/fluent-bit.conf" \
  -v "$(pwd)/logs:/logs" \
  fluent/fluent-bit
```

Run Grafana on the same network and add Loki (`http://loki:3100`) as a data
source:

```bash
docker run --rm -d --name grafana --network obs -p 3000:3000 grafana/grafana
```

Grafana will be at `http://localhost:3000` (default login `admin`/`admin`).

## Traces stack (planned)

Add `micrometer-tracing` with the OpenTelemetry bridge
(`micrometer-tracing-bridge-otel`) to generate spans for incoming requests and
outgoing calls, export them to **Tempo** (or Zipkin), and add that as a third
Grafana data source — enabling trace-to-logs and trace-to-metrics links from
a single Grafana instance.

## Project layout

- `controller/OrderController` — custom `Counter`/`Gauge` metrics + `@Timed`
- `controller/UserController` — example SLF4J logging
- `config/MeterConfig` — registers the `TimedAspect` so `@Timed` is active
- `prometheus.yml` — Prometheus scrape config for this app
