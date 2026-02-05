# trans-panle
一个设想中的转发面板
# 隧道转发面板开发路线图

## 项目概述
构建基于 Nginx + TLS + AmneziaWG 的端口转发管理面板，支持多入口多出口、负载均衡、IPv4/IPv6非对称路由。

**目标环境**: Debian 13  
**架构**: 管理面板机 + 多台隧道入口机 + 多台隧道出口机

---

## 技术栈

### 管理面板服务器
- **后端**: Python 3.11+ / FastAPI
- **前端**: Vue 3 + Element Plus + Vite
- **数据库**: PostgreSQL 15
- **任务队列**: Celery + Redis
- **API认证**: JWT

### 隧道服务器（入口/出口）
- **隧道协议**: AmneziaWG (WireGuard增强版)
- **流量转发**: Nginx (with stream module)
- **TLS加密**: Nginx TLS/SSL
- **进程管理**: systemd
- **监控代理**: Node Exporter + Custom Agent

---

## Phase 1: 基础架构 (2-3周)

### 1.1 环境准备与依赖安装脚本
**目标**: 一键部署各类服务器

#### 脚本1: `setup_panel.sh` - 管理面板机初始化
```bash
#!/bin/bash
# 安装 PostgreSQL, Redis, Python环境
# 配置防火墙规则
# 创建数据库和用户
# 安装 Nginx (反向代理面板Web界面)
```

#### 脚本2: `setup_tunnel_entry.sh` - 隧道入口机初始化
```bash
#!/bin/bash
# 安装 AmneziaWG 内核模块
# 安装 Nginx (with stream module)
# 配置 IPv4/IPv6 网络参数
# 安装监控代理
```

#### 脚本3: `setup_tunnel_exit.sh` - 隧道出口机初始化
```bash
#!/bin/bash
# 安装 AmneziaWG
# 配置端口转发规则
# 配置 IPv6 支持
# 安装监控代理
```

**交付物**:
- [x] 3个一键部署脚本
- [x] 环境验证脚本
- [x] 部署文档

---

### 1.2 数据库设计
**核心表结构**:

```sql
-- 服务器管理
CREATE TABLE servers (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100),
    ip_v4 VARCHAR(45),
    ip_v6 VARCHAR(45),
    server_type VARCHAR(20), -- 'entry', 'exit', 'panel'
    ssh_port INT DEFAULT 22,
    ssh_user VARCHAR(50),
    ssh_key_path TEXT,
    status VARCHAR(20), -- 'online', 'offline', 'error'
    created_at TIMESTAMP,
    updated_at TIMESTAMP
);

-- 隧道配置
CREATE TABLE tunnels (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100),
    entry_server_id INT REFERENCES servers(id),
    exit_server_id INT REFERENCES servers(id),
    amneziawg_config JSONB, -- AmneziaWG配置
    status VARCHAR(20), -- 'active', 'inactive', 'error'
    created_at TIMESTAMP
);

-- 端口转发规则
CREATE TABLE forward_rules (
    id SERIAL PRIMARY KEY,
    tunnel_id INT REFERENCES tunnels(id),
    listen_port INT,
    target_host VARCHAR(255),
    target_port INT,
    protocol VARCHAR(10), -- 'tcp', 'udp', 'both'
    tls_enabled BOOLEAN DEFAULT true,
    load_balance_group VARCHAR(100), -- 负载均衡组名
    status VARCHAR(20),
    created_at TIMESTAMP
);

-- 负载均衡组
CREATE TABLE load_balance_groups (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) UNIQUE,
    strategy VARCHAR(20), -- 'round_robin', 'least_conn', 'ip_hash'
    health_check_interval INT DEFAULT 30
);

-- 数据备份配置
CREATE TABLE backup_configs (
    id SERIAL PRIMARY KEY,
    backup_server_id INT REFERENCES servers(id),
    backup_path VARCHAR(255),
    schedule VARCHAR(50), -- cron表达式
    retention_days INT DEFAULT 7,
    enabled BOOLEAN DEFAULT true
);

-- 操作日志
CREATE TABLE operation_logs (
    id SERIAL PRIMARY KEY,
    operator VARCHAR(100),
    action VARCHAR(50),
    target_type VARCHAR(50),
    target_id INT,
    details JSONB,
    created_at TIMESTAMP
);
```

**交付物**:
- [x] SQL迁移脚本
- [x] 数据库ER图
- [x] 索引优化方案

---

### 1.3 核心后端API框架
**目录结构**:
```
panel_backend/
├── app/
│   ├── api/
│   │   ├── v1/
│   │   │   ├── servers.py      # 服务器管理API
│   │   │   ├── tunnels.py      # 隧道管理API
│   │   │   ├── forwards.py     # 转发规则API
│   │   │   └── backups.py      # 备份管理API
│   ├── core/
│   │   ├── config.py           # 配置管理
│   │   ├── security.py         # 认证授权
│   │   └── ssh_client.py       # SSH执行器
│   ├── models/                 # SQLAlchemy模型
│   ├── schemas/                # Pydantic schemas
│   └── services/
│       ├── amneziawg.py        # AmneziaWG配置生成
│       ├── nginx_config.py     # Nginx配置生成
│       └── backup.py           # 备份服务
├── alembic/                    # 数据库迁移
└── main.py
```

**关键功能模块**:
1. SSH远程命令执行（paramiko）
2. AmneziaWG配置文件生成与分发
3. Nginx配置文件动态生成
4. 服务器状态监控

**交付物**:
- [x] FastAPI基础框架
- [x] 认证中间件
- [x] SSH执行器
- [x] API文档（自动生成）

---

## Phase 2: 核心功能开发 (3-4周)

### 2.1 服务器管理模块

**功能点**:
- 添加/编辑/删除服务器
- SSH连接测试
- 批量导入服务器（CSV/JSON）
- 服务器分组管理
- 实时状态监控（CPU/内存/网络）

**前端界面**:
```
服务器列表页面
├── 筛选器（类型、状态、分组）
├── 批量操作按钮
├── 表格
│   ├── 名称 | IP | 类型 | 状态 | 操作
└── 添加服务器对话框
```

**后端API**:
```python
POST   /api/v1/servers          # 添加服务器
GET    /api/v1/servers          # 获取服务器列表
PUT    /api/v1/servers/{id}     # 更新服务器
DELETE /api/v1/servers/{id}     # 删除服务器
POST   /api/v1/servers/batch    # 批量导入
GET    /api/v1/servers/{id}/status  # 获取服务器状态
POST   /api/v1/servers/{id}/test    # 测试SSH连接
```

**交付物**:
- [x] 服务器CRUD API
- [x] 前端管理界面
- [x] 批量导入功能
- [x] SSH连接测试

---

### 2.2 AmneziaWG隧道建立

**自动化流程**:
1. 用户在面板选择入口机和出口机
2. 后端生成AmneziaWG配置
3. 通过SSH分发配置到入口/出口机
4. 启动AmneziaWG服务
5. 验证隧道连通性

**配置生成示例**:
```python
# services/amneziawg.py
class AmneziaWGService:
    def generate_keypair(self):
        # 生成密钥对
        pass
    
    def create_tunnel_config(self, entry_server, exit_server):
        # 入口机配置
        entry_config = f"""
[Interface]
PrivateKey = {entry_private_key}
Address = 10.200.0.1/24
ListenPort = 51820
Jc = 4
Jmin = 40
Jmax = 70
S1 = 86
S2 = 45
H1 = 1234567890
H2 = 987654321
H3 = 1122334455
H4 = 5544332211

[Peer]
PublicKey = {exit_public_key}
Endpoint = {exit_server.ip_v6}:51820
AllowedIPs = 10.200.0.2/32
PersistentKeepalive = 25
"""
        
        # 出口机配置
        exit_config = f"""
[Interface]
PrivateKey = {exit_private_key}
Address = 10.200.0.2/24
ListenPort = 51820
Jc = 4
Jmin = 40
Jmax = 70
S1 = 86
S2 = 45
H1 = 1234567890
H2 = 987654321
H3 = 1122334455
H4 = 5544332211

[Peer]
PublicKey = {entry_public_key}
Endpoint = {entry_server.ip_v4}:51820
AllowedIPs = 10.200.0.1/32
"""
        return entry_config, exit_config
```

**部署脚本**:
```bash
# deploy_tunnel.sh
#!/bin/bash
SERVER_IP=$1
CONFIG_FILE=$2

# 上传配置文件
scp $CONFIG_FILE root@$SERVER_IP:/etc/amnezia/amneziawg/wg0.conf

# 启动隧道
ssh root@$SERVER_IP << 'EOF'
systemctl enable amneziawg@wg0
systemctl restart amneziawg@wg0
wg show
EOF
```

**交付物**:
- [x] AmneziaWG配置生成器
- [x] 自动部署脚本
- [x] 隧道管理API
- [x] 连通性测试工具

---

### 2.3 Nginx端口转发配置

**Nginx Stream配置生成**:
```python
# services/nginx_config.py
class NginxConfigService:
    def generate_stream_config(self, forward_rule):
        if forward_rule.tls_enabled:
            config = f"""
stream {{
    upstream backend_{forward_rule.id} {{
        {self._generate_upstream_servers(forward_rule)}
    }}
    
    server {{
        listen {forward_rule.listen_port} ssl;
        ssl_certificate /etc/nginx/certs/server.crt;
        ssl_certificate_key /etc/nginx/certs/server.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        ssl_ciphers HIGH:!aNULL:!MD5;
        
        proxy_pass backend_{forward_rule.id};
        proxy_connect_timeout 10s;
        proxy_timeout 30s;
    }}
}}
"""
        else:
            config = f"""
stream {{
    upstream backend_{forward_rule.id} {{
        {self._generate_upstream_servers(forward_rule)}
    }}
    
    server {{
        listen {forward_rule.listen_port};
        proxy_pass backend_{forward_rule.id};
    }}
}}
"""
        return config
```

**TLS证书自动化**:
- 使用 acme.sh 自动申请证书
- 支持自签名证书（内网环境）
- 证书自动续期

**交付物**:
- [x] Nginx配置生成器
- [x] TLS证书管理
- [x] 配置热重载功能
- [x] 转发规则API

---

### 2.4 前端管理界面

**主要页面**:

1. **Dashboard（仪表盘）**
   - 服务器在线统计
   - 隧道状态概览
   - 流量统计图表
   - 最近操作日志

2. **服务器管理**
   - 服务器列表
   - 添加/编辑服务器
   - 批量操作

3. **隧道管理**
   - 隧道列表
   - 创建隧道（选择入口/出口）
   - 隧道状态监控

4. **转发规则**
   - 规则列表
   - 添加规则
   - 负载均衡配置

5. **备份管理**
   - 备份任务配置
   - 备份历史
   - 数据恢复

**UI组件库**: Element Plus
**状态管理**: Pinia
**路由**: Vue Router

**交付物**:
- [x] 完整前端界面
- [x] 响应式设计
- [x] 暗色主题支持

---

## Phase 3: 高级功能 (2-3周)

### 3.1 负载均衡

**支持策略**:
1. **轮询（Round Robin）**: 默认策略
2. **最少连接（Least Connections）**: 需要Nginx Plus或使用Lua脚本
3. **IP Hash**: 基于客户端IP分配

**Nginx配置示例**:
```nginx
upstream backend_group_1 {
    least_conn;  # 最少连接策略
    
    server 10.200.0.2:8080 weight=5;
    server 10.200.0.3:8080 weight=3;
    server 10.200.0.4:8080 backup;  # 备份服务器
    
    # 健康检查（需要Nginx Plus或第三方模块）
    health_check interval=5s fails=3 passes=2;
}
```

**健康检查实现**:
- 使用 Celery 定时任务检测后端存活
- 动态调整 upstream 配置
- 自动摘除故障节点

**交付物**:
- [x] 负载均衡策略实现
- [x] 健康检查机制
- [x] 动态节点管理

---

### 3.2 IPv4/IPv6 非对称路由

**需求分析**:
- 国内入口机 → 国外隧道机（IPv4）
- 国外隧道机 → 国内出口机（IPv6）

**实现方案**:

```bash
# 入口机路由配置
# 流量通过 AmneziaWG 隧道到国外机（IPv4）
ip route add {国外段IP} via 10.200.0.2 dev wg0

# 出口机路由配置
# 返回流量走 IPv6 直连回国内
ip -6 route add {国内IPv6段} via {国内机IPv6} dev eth0

# iptables SNAT/DNAT规则
iptables -t nat -A POSTROUTING -o wg0 -j MASQUERADE
ip6tables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
```

**策略路由表**:
```python
class AsymmetricRouteService:
    def configure_routes(self, tunnel):
        entry_server = tunnel.entry_server
        exit_server = tunnel.exit_server
        
        # 入口机：添加到国外的IPv4路由
        entry_cmds = [
            f"ip route add {exit_server.ip_v4}/32 via 10.200.0.2 dev wg0",
            "iptables -t nat -A POSTROUTING -o wg0 -j MASQUERADE"
        ]
        
        # 出口机：添加返回国内的IPv6路由
        exit_cmds = [
            f"ip -6 route add {entry_server.ip_v6}/128 via fe80::1 dev eth0",
            "ip6tables -t nat -A POSTROUTING -o eth0 -j MASQUERADE"
        ]
        
        self.execute_commands(entry_server, entry_cmds)
        self.execute_commands(exit_server, exit_cmds)
```

**交付物**:
- [x] 非对称路由配置脚本
- [x] 路由验证工具
- [x] 性能优化建议

---

### 3.3 批量管理功能

**批量操作支持**:
1. 批量添加服务器（CSV导入）
2. 批量创建隧道
3. 批量修改转发规则
4. 批量启停服务
5. 批量更新配置

**CSV导入格式**:
```csv
name,ip_v4,ip_v6,server_type,ssh_port,ssh_user
entry-1,1.2.3.4,2001:db8::1,entry,22,root
entry-2,1.2.3.5,2001:db8::2,entry,22,root
exit-1,5.6.7.8,2001:db8::10,exit,22,root
```

**批量任务队列**:
```python
# tasks/batch_operations.py
from celery import group, chain

@celery.task
def batch_create_tunnels(tunnel_configs):
    tasks = []
    for config in tunnel_configs:
        tasks.append(create_tunnel.s(config))
    
    # 并行执行
    job = group(tasks)
    result = job.apply_async()
    
    return result.get()
```

**交付物**:
- [x] CSV导入/导出
- [x] 批量任务队列
- [x] 进度追踪界面

---

### 3.4 自动数据备份

**备份策略**:
1. **全量备份**: 每天凌晨3点
2. **增量备份**: 每6小时
3. **保留策略**: 本地7天，远程30天

**备份内容**:
- PostgreSQL数据库
- Nginx配置文件
- AmneziaWG配置
- 操作日志

**实现方案**:
```python
# services/backup.py
class BackupService:
    def create_backup(self, backup_config):
        timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
        backup_file = f"panel_backup_{timestamp}.tar.gz"
        
        # 1. 导出数据库
        db_dump = f"pg_dump -U postgres panel_db > /tmp/db_{timestamp}.sql"
        
        # 2. 打包配置文件
        tar_cmd = f"""
        tar -czf /tmp/{backup_file} \
            /tmp/db_{timestamp}.sql \
            /etc/nginx/conf.d/ \
            /etc/amnezia/ \
            /var/log/panel/
        """
        
        # 3. 传输到备份服务器
        scp_cmd = f"scp /tmp/{backup_file} {backup_config.backup_server}:{backup_config.backup_path}/"
        
        # 4. 清理本地临时文件
        cleanup_cmd = f"rm /tmp/db_{timestamp}.sql /tmp/{backup_file}"
        
        self.execute_commands([db_dump, tar_cmd, scp_cmd, cleanup_cmd])
```

**数据恢复**:
```python
def restore_backup(self, backup_file):
    # 1. 从备份服务器下载
    # 2. 解压备份文件
    # 3. 恢复数据库
    # 4. 恢复配置文件
    # 5. 重启相关服务
```

**Cron调度**:
```python
# Celery Beat配置
from celery.schedules import crontab

app.conf.beat_schedule = {
    'full-backup-daily': {
        'task': 'tasks.backup.full_backup',
        'schedule': crontab(hour=3, minute=0),
    },
    'incremental-backup': {
        'task': 'tasks.backup.incremental_backup',
        'schedule': crontab(minute=0, hour='*/6'),
    },
}
```

**交付物**:
- [x] 自动备份服务
- [x] 数据恢复工具
- [x] 备份监控告警

---

## Phase 4: 监控与优化 (2周)

### 4.1 监控系统

**监控指标**:
- 服务器资源（CPU/内存/磁盘/网络）
- 隧道连接状态
- 转发流量统计
- 错误率和延迟

**技术方案**:
- Prometheus + Grafana
- 自定义监控代理

**监控代理**:
```python
# agent/monitor.py
import psutil
import requests

class MonitorAgent:
    def collect_metrics(self):
        return {
            'cpu_percent': psutil.cpu_percent(),
            'memory_percent': psutil.virtual_memory().percent,
            'network_io': psutil.net_io_counters()._asdict(),
            'tunnel_status': self.check_tunnel_status(),
        }
    
    def send_to_panel(self, metrics):
        requests.post(
            f"{PANEL_URL}/api/v1/metrics",
            json=metrics,
            headers={'Authorization': f'Bearer {API_TOKEN}'}
        )
```

**交付物**:
- [x] Prometheus集成
- [x] Grafana仪表盘
- [x] 告警规则配置

---

### 4.2 性能优化

**优化项**:
1. **数据库查询优化**: 添加索引，使用连接池
2. **缓存机制**: Redis缓存热点数据
3. **异步任务**: Celery处理耗时操作
4. **Nginx性能调优**: worker进程数、缓冲区大小

**Nginx优化配置**:
```nginx
# nginx.conf
worker_processes auto;
worker_rlimit_nofile 65535;

events {
    worker_connections 10240;
    use epoll;
    multi_accept on;
}

stream {
    proxy_buffer_size 16k;
    proxy_connect_timeout 10s;
    proxy_timeout 30s;
}
```

**交付物**:
- [x] 性能测试报告
- [x] 优化配置方案
- [x] 压力测试脚本

---

### 4.3 安全加固

**安全措施**:
1. **API安全**: JWT认证 + RBAC权限控制
2. **SSH密钥管理**: 密钥加密存储
3. **TLS配置**: 强制TLS 1.2+，禁用弱加密套件
4. **防火墙规则**: 白名单IP访问
5. **审计日志**: 记录所有敏感操作

**实现**:
```python
# core/security.py
from passlib.context import CryptContext
from jose import JWTError, jwt

class SecurityService:
    def create_access_token(self, data: dict):
        to_encode = data.copy()
        expire = datetime.utcnow() + timedelta(hours=24)
        to_encode.update({"exp": expire})
        return jwt.encode(to_encode, SECRET_KEY, algorithm=ALGORITHM)
    
    def verify_token(self, token: str):
        try:
            payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
            return payload
        except JWTError:
            raise HTTPException(status_code=401, detail="Invalid token")
```

**交付物**:
- [x] 安全检查清单
- [x] 加固脚本
- [x] 漏洞扫描报告

---

## Phase 5: 测试与文档 (1-2周)

### 5.1 测试

**测试类型**:
1. **单元测试**: pytest覆盖率 > 80%
2. **集成测试**: 端到端流程测试
3. **压力测试**: 模拟100+服务器管理
4. **兼容性测试**: Debian 13环境验证

**测试用例**:
```python
# tests/test_tunnel.py
def test_create_tunnel():
    response = client.post("/api/v1/tunnels", json={
        "name": "test-tunnel",
        "entry_server_id": 1,
        "exit_server_id": 2
    })
    assert response.status_code == 200
    assert "tunnel_id" in response.json()

def test_tunnel_connectivity():
    # 验证隧道连通性
    pass
```

**交付物**:
- [x] 测试套件
- [x] 测试报告
- [x] Bug修复

---

### 5.2 文档

**文档清单**:
1. **部署文档**: 完整的安装部署指南
2. **用户手册**: 功能使用说明（带截图）
3. **API文档**: Swagger自动生成
4. **运维手册**: 故障排查、备份恢复
5. **开发文档**: 架构设计、代码规范

**示例目录**:
```
docs/
├── installation.md      # 安装部署
├── user_guide.md        # 用户手册
├── api_reference.md     # API文档
├── ops_manual.md        # 运维手册
├── architecture.md      # 架构设计
└── troubleshooting.md   # 故障排查
```

**交付物**:
- [x] 完整文档集
- [x] 视频教程（可选）

---

## 项目时间线

| 阶段 | 时间 | 里程碑 |
|------|------|--------|
| Phase 1: 基础架构 | 第1-3周 | 环境搭建完成，数据库设计完成 |
| Phase 2: 核心功能 | 第4-7周 | 服务器管理、隧道建立、转发配置完成 |
| Phase 3: 高级功能 | 第8-10周 | 负载均衡、非对称路由、批量管理、自动备份完成 |
| Phase 4: 监控优化 | 第11-12周 | 监控系统、性能优化、安全加固完成 |
| Phase 5: 测试文档 | 第13-14周 | 测试通过，文档完善 |

**总计**: 14周（约3.5个月）

---

## 关键风险与应对

| 风险 | 影响 | 应对措施 |
|------|------|----------|
| AmneziaWG在Debian 13兼容性问题 | 高 | 提前在测试环境验证，准备回退到标准WireGuard方案 |
| 大规模服务器管理性能瓶颈 | 中 | 引入消息队列，异步处理，实施分级缓存 |
| IPv6网络环境差异 | 中 | 提供纯IPv4模式作为备选 |
| SSH密钥管理安全性 | 高 | 使用加密存储，定期轮换密钥 |

---

## 下一步行动

### 立即开始:
1. **准备3台Debian 13测试机** (1台面板机 + 1台入口 + 1台出口)
2. **安装基础依赖**: Python 3.11, PostgreSQL 15, Redis
3. **验证AmneziaWG安装**: 确认在Debian 13上可正常编译和运行
4. **搭建开发环境**: Git仓库、IDE配置

### 本周目标:
- [ ] 完成`setup_panel.sh`脚本
- [ ] 完成`setup_tunnel_entry.sh`脚本
- [ ] 完成`setup_tunnel_exit.sh`脚本
- [ ] 初始化数据库Schema
- [ ] 搭建FastAPI基础框架

---

## 资源需求

### 人力:
- **后端开发**: 1人（Python/FastAPI）
- **前端开发**: 1人（Vue 3）
- **DevOps**: 0.5人（兼职，处理部署和监控）

### 服务器:
- **开发环境**: 3台（面板+入口+出口）
- **生产环境**: 按实际需求（几十台）

### 第三方服务:
- 域名（用于TLS证书）
- （可选）Grafana Cloud账号

---

## 联系与支持

如需技术支持或遇到问题，请记录详细错误日志和环境信息。

**项目成功标准**:
✅ 可以稳定管理50+台服务器  
✅ 隧道建立成功率 > 99%  
✅ 配置变更生效时间 < 30秒  
✅ 支持IPv4/IPv6混合路由  
✅ 自动备份恢复成功率100%  
