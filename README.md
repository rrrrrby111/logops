# LogOps 日志分析服务

基于 Bash、Nginx、PostgreSQL 和 Docker Compose，实现日志分析、报告展示、统计快照、运行巡检与定时任务。

## 1. 运行环境

- Ubuntu 22.04，x86_64
- Docker Engine 24，Docker Compose v2
- Bash、Git、awk、sed、grep、curl、coreutils、util-linux
- cron：运行定时任务
- ShellCheck：检查脚本规范

当前验证环境：Docker 24.0.9、Compose 2.24.7。

当前用户需要具有 Docker 操作权限。基础镜像为：

- nginx:alpine
- postgres:16-alpine

如果服务器无法访问 Docker Hub，可提前在其他电脑下载并打包：

```bash
docker pull --platform linux/amd64 nginx:alpine
docker pull --platform linux/amd64 postgres:16-alpine
docker save -o logops-images.tar nginx:alpine postgres:16-alpine
```

将镜像包上传到目标服务器后执行：

```bash
docker load -i /实际路径/logops-images.tar
```

镜像包不提交到 Git。

## 2. 快速开始

获取仓库并进入 logops 目录后，执行：

```bash
./init.sh
bash scripts/generate_sample.sh
./deploy.sh
```

第二条生成课程演示使用的 10 万行模拟日志，已有日志时跳过。

使用实际日志时，将文件放到 data/logs，并修改 .env 中的 LOG_FILE，不需要执行样例生成脚本。

部署后访问：

```text
http://服务器公网IP:8080
```

端口由 .env 中的 WEB_PORT 控制。云服务器安全组需要允许该端口入站。

数据库不映射宿主机端口。

## 3. 配置说明

init.sh 根据 .env.example 创建 .env，并生成随机数据库密码。

重复初始化不会覆盖已有 .env。.env 不提交到 Git。

主要配置：

| 配置项 | 含义 |
|---|---|
| WEB_PORT | 网页端口 |
| DB_PORT | 数据库内部端口 |
| POSTGRES_DB | 数据库名称 |
| POSTGRES_USER | 数据库用户 |
| POSTGRES_PASSWORD | 数据库密码 |
| LOG_FILE | 输入日志路径 |
| TOP_N | 热门 URL 数量 |
| DISK_THRESHOLD | 磁盘告警阈值，默认 80 |
| MEM_THRESHOLD | 内存告警阈值，默认 90 |

## 4. 项目结构

| 文件或目录 | 用途 |
|---|---|
| init.sh | 检查依赖、创建目录、生成配置 |
| analyze.sh | 日志分析与报表生成 |
| check.sh | 磁盘、内存、容器和网页巡检 |
| deploy.sh | 一键部署和失败时的服务恢复 |
| Dockerfile | 非 root Web 镜像 |
| compose.yml | 服务、数据卷、网络和健康检查 |
| conf/ | Nginx 配置与 cron 示例 |
| db/ | 数据库初始化 SQL |
| scripts/ | 样例生成、入库、定时报表、备份恢复验证 |
| web/ | 静态看板 |
| data/logs/ | 输入访问日志 |
| out/ | 报告、归档及运行日志 |
| backups/ | 数据库备份 |

## 5. 日志分析

支持标准 Nginx/Apache combined 访问日志。

```bash
./analyze.sh --log data/logs/access.log --top 10 --out out
```

输出内容：

- 总请求数、独立 IP 数
- TOP N URL
- 状态码分布
- 5xx 状态码与 URL 明细
- 按日期、小时和日志时区统计的请求趋势

输出文件：

- out/report.md
- out/summary.csv
- out/errors5xx.log

网页读取 summary.csv，刷新按钮重新读取报告文件。

空白行跳过；无法解析的非空行会报错，停止更新报告。

## 6. 巡检与定时任务

手动巡检：

```bash
./check.sh
echo $?
```

磁盘使用率超过 80%、内存使用率超过 90%、容器异常或网页健康接口不可用时告警。

退出码：

- 0：正常
- 1：运行异常
- 2：参数错误

告警文件：out/alert.log。

conf/crontab.example 提供每天 02:00 生成报告、每 5 分钟巡检的示例。

安装前：

1. 根据部署位置修改其中的绝对路径。
2. 检查服务器时区。
3. 用 crontab -l 检查已有任务，存在其他任务时合并保留。

当前用户没有其他任务时，可执行：

```bash
crontab conf/crontab.example
crontab -l
```

任务输出：

- out/cron-report.log
- out/cron-check.log

每日报告分析 LOG_FILE 的全部内容，按执行日期保存统计快照，并归档到 out/history/YYYY-MM-DD。

## 7. 数据库与备份

手动导入报告：

```bash
bash scripts/import_report.sh
```

同一天重新导入会替换当天快照，不重复累加；其他日期的数据保留。

备份：

```bash
bash scripts/backup_db.sh
```

脚本输出备份路径及 SHA-256 校验文件。

恢复验证：

```bash
bash scripts/verify_restore.sh backups/实际备份文件名.dump
```

验证脚本新建临时数据库，恢复后与当前数据库全部指标对比，最后删除临时数据库。对比期间应避免更新统计数据。

## 8. 验收操作

初始化幂等：

```bash
./init.sh
sha256sum .env > /tmp/logops-env.sha256
./init.sh
sha256sum -c /tmp/logops-env.sha256
```

检查服务和运行用户：

```bash
docker compose ps
docker compose exec -T web whoami
docker images logops-web
```

Web 用户应为 nginx，两个容器应为 healthy。

故障告警与恢复：

```bash
docker compose stop web
./check.sh
echo $?
tail -n 5 out/alert.log
docker compose up -d --no-build --wait --wait-timeout 120
```

数据持久化：

```bash
docker compose down
docker compose up -d --no-build --wait --wait-timeout 120
```

检查报告仍可访问、数据库记录仍保留。不要使用 down -v，该参数会删除命名数据卷。

查看挂载：

```bash
docker inspect "$(docker compose ps -q web)" --format '{{json .Mounts}}'
docker inspect "$(docker compose ps -q db)" --format '{{json .Mounts}}'
```

样例数据正确结果：

| 指标 | 数值 |
|---|---:|
| 总请求数 | 100000 |
| 独立 IP 数 | 200 |
| 不同 URL 数 | 20 |
| 每个 URL 请求数 | 5000 |
| 200 请求数 | 80000 |
| 404 请求数 | 10000 |
| 500 请求数 | 5000 |
| 503 请求数 | 5000 |

## 9. 部署失败处理

已有 Web 容器时，部署脚本记录原镜像；启动阶段发生错误后，尝试恢复原 Web 镜像。

首次部署失败时移除本次新建的容器，保留数据库数据卷、日志和报告。

回滚范围是容器服务，不还原已修改的宿主机配置文件和报告。入库使用独立事务，失败时不提交本次数据库更新。

## 10. 小组分工

| 姓名 | 学号 | 角色 | 负责模块 |
|---|---|---|---|
| 待填写 | 待填写 | 待填写 | 待填写 |