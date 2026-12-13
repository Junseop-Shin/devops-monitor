# hostmon — ClickHouse 기반 호스트 모니터링

맥미니와 Windows 서버의 자원 사용량, 컨테이너 사용량, 공개 사이트 응답을 ClickHouse에 모으고 Grafana로 본다.
상위 폴더의 Prometheus 스택을 대체한다. 기존 코드는 기록용으로 남겨 두고 배포 워크플로는 꺼 두었다.

```mermaid
flowchart LR
  subgraph Windows
    WA["hostmon-agent 서비스 · host_metrics · docker_stats"]
  end
  subgraph 맥미니
    MA["hostmon-agent LaunchAgent · host_metrics · docker_stats · http_check"]
    GW["gateway (OTLP 수신)"]
    CH[("ClickHouse · hostmon")]
    GF[Grafana]
  end
  WA -- "OTLP + Bearer 토큰" --> OT["otel.nuclearbomb6518.com"] --> GW
  MA --> GW --> CH
  GF -- "읽기 전용 grafana 계정" --> CH
  GF -- 알림 --> SL[Slack]
  BR[브라우저] --> MO["monitoring.nuclearbomb6518.com"] --> GF
```

## 구성

| 구성 요소 | 위치 | 비고 |
|---|---|---|
| ClickHouse | 맥 컨테이너 | DB `hostmon`, 보관 15일(TTL), 메모리 상한 1GB |
| gateway | 맥 컨테이너, `127.0.0.1:4319` | ClickHouse에 쓰는 유일한 경로. Bearer 토큰이 없으면 401 |
| Grafana | 맥 컨테이너, `127.0.0.1:3000` | 대시보드 2개(호스트 개요, 컨테이너), 알림 5개 |
| 맥 에이전트 | LaunchAgent `com.nuclearbomb6518.hostmon-agent` | 사이트 응답 확인도 여기서 한다 |
| 맥 메모리 스크립트 | LaunchAgent `com.nuclearbomb6518.hostmon-mac-memory` | 1분마다 macOS 메모리 압력과 스왑 사용량을 보낸다 |
| Windows 에이전트 | 서비스 `hostmon-agent`, `C:\hostmon` | 터널 주소로 보낸다 |

에이전트를 컨테이너가 아닌 네이티브로 돌리는 이유가 있다. 맥과 Windows의 Docker Desktop은 리눅스 VM 위에서 돌기
때문에, 컨테이너 안에서 재면 호스트가 아니라 VM의 수치가 나온다.

맥 메모리는 수집기 값 대신 `agents/mac-memory.sh`가 보내는 값을 쓴다. 수집기는 파일 캐시까지 사용량에 넣어서 실제보다
20%p 넘게 높게 나오고, paging 스크래퍼는 macOS에서 스왑을 읽지 못한다.

이 ClickHouse는 xyle의 ClickHouse와 별개다. xyle 쪽 계정은 xyle 레포의 XML로만 만들 수 있어서, 같은 인스턴스를
쓰려면 사업용 레포에 개인 인프라 설정을 넣어야 했다.

## 비밀값

- `../.env`: `GRAFANA_PASSWORD`, `SLACK_WEBHOOK_URL` (예전 스택과 같이 쓴다)
- `.env`: `CLICKHOUSE_PASSWORD`, `GRAFANA_CH_PASSWORD`, `OTLP_TOKEN` (`.env.example` 참고)
- 에이전트 토큰 파일: 맥 `~/.config/hostmon/token`, Windows `C:\hostmon\token`. 내용은 `OTLP_TOKEN`과 같고 줄바꿈이 없어야 한다

## 실행

```bash
cd clickhouse
docker compose --env-file ../.env --env-file .env up -d
agents/install-mac.sh
```

Windows는 `agents/agent-windows.yaml`을 `C:\hostmon\agent.yaml`로, 토큰을 `C:\hostmon\token`으로 복사한 뒤
관리자 PowerShell에서 실행한다.

```powershell
powershell -ExecutionPolicy Bypass -File C:\hostmon\install-windows.ps1
```

터널은 맥 `~/.cloudflared/config.yml`에 두 경로가 있어야 한다.

```yaml
  - hostname: monitoring.nuclearbomb6518.com
    service: http://localhost:3000
  - hostname: otel.nuclearbomb6518.com
    service: http://localhost:4319
```

## 알림

| 규칙 | 조건 |
|---|---|
| 호스트 끊김 | 5분 넘게 지표 없음 (호스트 목록은 쿼리 안에 고정) |
| CPU 과부하 | 5분 평균 90% 초과가 10분 지속 |
| 메모리 부족 | 5분 평균 90% 초과가 10분 지속 |
| 디스크 부족 | 85% 초과가 5분 지속 |
| 사이트 다운 | 3분 동안 2xx·3xx·4xx 응답이 한 번도 없음 |

techfeed-api는 루트 경로에 404를 돌려주는 게 정상이라 4xx도 응답으로 친다.

## 확인 방법

```bash
# 호스트별 마지막 수신 시각
docker exec -i hostmon-clickhouse-1 bash -c 'clickhouse-client -u hostmon --password "$CLICKHOUSE_PASSWORD"' <<'SQL'
SELECT ResourceAttributes['host.name'] AS host, max(TimeUnix) FROM hostmon.otel_metrics_gauge GROUP BY host
SQL
```

맥 에이전트 로그는 `~/Library/Logs/hostmon-agent.log`, Windows 에이전트 로그는 이벤트 뷰어의 Application 로그에 있다.
