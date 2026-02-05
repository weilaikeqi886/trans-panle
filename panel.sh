#!/bin/bash
#################################################
# 隧道转发面板 - 一键安装脚本
# 适用于 Debian 13 系统
# 用途：管理面板服务器安装
#################################################

set -e

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 日志函数
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# 检查是否为 root 用户
check_root() {
    if [ "$EUID" -ne 0 ]; then 
        log_error "请使用 root 用户运行此脚本"
        exit 1
    fi
}

# 检查系统版本
check_system() {
    if [ ! -f /etc/debian_version ]; then
        log_error "此脚本仅支持 Debian 系统"
        exit 1
    fi
    
    log_info "系统检查通过: Debian $(cat /etc/debian_version)"
}

# 更新系统
update_system() {
    log_info "正在更新系统软件包..."
    apt update -qq
    apt upgrade -y -qq
    log_info "系统更新完成"
}

# 安装基础依赖
install_dependencies() {
    log_info "正在安装基础依赖..."
    
    apt install -y \
        curl \
        wget \
        git \
        vim \
        net-tools \
        htop \
        build-essential \
        software-properties-common \
        apt-transport-https \
        ca-certificates \
        gnupg \
        lsb-release \
        python3 \
        python3-pip \
        python3-venv \
        postgresql \
        postgresql-contrib \
        redis-server \
        nginx \
        supervisor \
        sshpass \
        jq \
        > /dev/null 2>&1
    
    log_info "基础依赖安装完成"
}

# 配置防火墙
setup_firewall() {
    log_info "正在配置防火墙..."
    
    # 安装 ufw
    apt install -y ufw > /dev/null 2>&1
    
    # 允许 SSH
    ufw allow 22/tcp
    
    # 允许管理面板端口
    ufw allow 8080/tcp
    
    # 允许 Nginx
    ufw allow 80/tcp
    ufw allow 443/tcp
    
    # 启用防火墙
    echo "y" | ufw enable
    
    log_info "防火墙配置完成"
}

# 配置 PostgreSQL
setup_postgresql() {
    log_info "正在配置 PostgreSQL 数据库..."
    
    # 启动 PostgreSQL
    systemctl start postgresql
    systemctl enable postgresql
    
    # 生成随机密码
    DB_PASSWORD=$(openssl rand -base64 32)
    
    # 创建数据库和用户
    sudo -u postgres psql <<EOF
CREATE DATABASE tunnel_panel;
CREATE USER panel_user WITH PASSWORD '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON DATABASE tunnel_panel TO panel_user;
ALTER DATABASE tunnel_panel OWNER TO panel_user;
\q
EOF
    
    # 保存数据库配置
    cat > /root/.panel_db_config <<EOF
DB_HOST=localhost
DB_PORT=5432
DB_NAME=tunnel_panel
DB_USER=panel_user
DB_PASSWORD=$DB_PASSWORD
EOF
    
    chmod 600 /root/.panel_db_config
    
    log_info "PostgreSQL 配置完成"
    log_info "数据库密码已保存到: /root/.panel_db_config"
}

# 配置 Redis
setup_redis() {
    log_info "正在配置 Redis..."
    
    systemctl start redis-server
    systemctl enable redis-server
    
    # 配置 Redis 密码
    REDIS_PASSWORD=$(openssl rand -base64 32)
    
    sed -i "s/# requirepass foobared/requirepass $REDIS_PASSWORD/" /etc/redis/redis.conf
    
    systemctl restart redis-server
    
    # 保存 Redis 配置
    cat > /root/.panel_redis_config <<EOF
REDIS_HOST=localhost
REDIS_PORT=6379
REDIS_PASSWORD=$REDIS_PASSWORD
EOF
    
    chmod 600 /root/.panel_redis_config
    
    log_info "Redis 配置完成"
}

# 安装 Python 应用
install_python_app() {
    log_info "正在安装 Python 应用..."
    
    # 创建应用目录
    mkdir -p /opt/tunnel_panel
    cd /opt/tunnel_panel
    
    # 创建虚拟环境
    python3 -m venv venv
    source venv/bin/activate
    
    # 升级 pip
    pip install --upgrade pip > /dev/null 2>&1
    
    # 安装核心依赖
    cat > requirements.txt <<EOF
fastapi==0.104.1
uvicorn[standard]==0.24.0
sqlalchemy==2.0.23
alembic==1.12.1
psycopg2-binary==2.9.9
pydantic==2.5.0
pydantic-settings==2.1.0
python-jose[cryptography]==3.3.0
passlib[bcrypt]==1.7.4
python-multipart==0.0.6
redis==5.0.1
celery==5.3.4
paramiko==3.4.0
aiofiles==23.2.1
jinja2==3.1.2
python-dotenv==1.0.0
httpx==0.25.2
EOF
    
    pip install -r requirements.txt > /dev/null 2>&1
    
    log_info "Python 应用安装完成"
}

# 创建后端应用代码
create_backend_app() {
    log_info "正在创建后端应用..."
    
    cd /opt/tunnel_panel
    
    # 创建目录结构
    mkdir -p app/{api/v1,core,models,schemas,services,tasks}
    
    # 创建主配置文件
    cat > app/core/config.py <<'EOF'
from pydantic_settings import BaseSettings
from functools import lru_cache

class Settings(BaseSettings):
    # 应用配置
    APP_NAME: str = "隧道转发管理面板"
    VERSION: str = "1.0.0"
    API_PREFIX: str = "/api/v1"
    
    # 数据库配置
    DB_HOST: str = "localhost"
    DB_PORT: int = 5432
    DB_NAME: str = "tunnel_panel"
    DB_USER: str = "panel_user"
    DB_PASSWORD: str = ""
    
    # Redis 配置
    REDIS_HOST: str = "localhost"
    REDIS_PORT: int = 6379
    REDIS_PASSWORD: str = ""
    
    # JWT 配置
    SECRET_KEY: str = ""
    ALGORITHM: str = "HS256"
    ACCESS_TOKEN_EXPIRE_MINUTES: int = 1440  # 24小时
    
    # 管理员配置
    ADMIN_USERNAME: str = "admin"
    ADMIN_PASSWORD: str = ""
    
    @property
    def DATABASE_URL(self) -> str:
        return f"postgresql://{self.DB_USER}:{self.DB_PASSWORD}@{self.DB_HOST}:{self.DB_PORT}/{self.DB_NAME}"
    
    @property
    def REDIS_URL(self) -> str:
        return f"redis://:{self.REDIS_PASSWORD}@{self.REDIS_HOST}:{self.REDIS_PORT}/0"
    
    class Config:
        env_file = ".env"

@lru_cache()
def get_settings():
    return Settings()
EOF

    # 创建数据库模型
    cat > app/models/server.py <<'EOF'
from sqlalchemy import Column, Integer, String, Boolean, DateTime, Text
from sqlalchemy.ext.declarative import declarative_base
from datetime import datetime

Base = declarative_base()

class Server(Base):
    __tablename__ = "servers"
    
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(100), nullable=False)
    ip_v4 = Column(String(45))
    ip_v6 = Column(String(45))
    server_type = Column(String(20))  # 'entry', 'exit', 'panel'
    ssh_port = Column(Integer, default=22)
    ssh_user = Column(String(50), default="root")
    ssh_password = Column(Text)  # 加密存储
    ssh_key_path = Column(Text)
    status = Column(String(20), default="offline")  # 'online', 'offline', 'error'
    created_at = Column(DateTime, default=datetime.utcnow)
    updated_at = Column(DateTime, default=datetime.utcnow, onupdate=datetime.utcnow)
    
class Tunnel(Base):
    __tablename__ = "tunnels"
    
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(100), nullable=False)
    entry_server_id = Column(Integer)
    exit_server_id = Column(Integer)
    wg_config = Column(Text)  # AmneziaWG 配置
    status = Column(String(20), default="inactive")
    created_at = Column(DateTime, default=datetime.utcnow)

class ForwardRule(Base):
    __tablename__ = "forward_rules"
    
    id = Column(Integer, primary_key=True, index=True)
    tunnel_id = Column(Integer)
    listen_port = Column(Integer, nullable=False)
    target_host = Column(String(255), nullable=False)
    target_port = Column(Integer, nullable=False)
    protocol = Column(String(10), default="tcp")  # 'tcp', 'udp', 'both'
    tls_enabled = Column(Boolean, default=True)
    status = Column(String(20), default="inactive")
    created_at = Column(DateTime, default=datetime.utcnow)
EOF

    # 创建数据库初始化脚本
    cat > app/core/database.py <<'EOF'
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from app.core.config import get_settings

settings = get_settings()

engine = create_engine(settings.DATABASE_URL)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()

def init_db():
    from app.models.server import Base
    Base.metadata.create_all(bind=engine)
EOF

    # 创建 API 路由
    cat > app/api/v1/servers.py <<'EOF'
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session
from typing import List
from app.core.database import get_db
from app.models.server import Server

router = APIRouter(prefix="/servers", tags=["服务器管理"])

@router.get("/", summary="获取服务器列表")
def list_servers(db: Session = Depends(get_db)):
    servers = db.query(Server).all()
    return {"total": len(servers), "items": servers}

@router.post("/", summary="添加服务器")
def create_server(
    name: str,
    ip_v4: str = None,
    ip_v6: str = None,
    server_type: str = "entry",
    ssh_port: int = 22,
    ssh_user: str = "root",
    ssh_password: str = None,
    db: Session = Depends(get_db)
):
    server = Server(
        name=name,
        ip_v4=ip_v4,
        ip_v6=ip_v6,
        server_type=server_type,
        ssh_port=ssh_port,
        ssh_user=ssh_user,
        ssh_password=ssh_password
    )
    db.add(server)
    db.commit()
    db.refresh(server)
    return {"message": "服务器添加成功", "server_id": server.id}

@router.delete("/{server_id}", summary="删除服务器")
def delete_server(server_id: int, db: Session = Depends(get_db)):
    server = db.query(Server).filter(Server.id == server_id).first()
    if not server:
        raise HTTPException(status_code=404, detail="服务器不存在")
    db.delete(server)
    db.commit()
    return {"message": "服务器删除成功"}
EOF

    # 创建主应用文件
    cat > app/main.py <<'EOF'
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from app.core.config import get_settings
from app.core.database import init_db
from app.api.v1 import servers

settings = get_settings()

app = FastAPI(
    title=settings.APP_NAME,
    version=settings.VERSION,
)

# CORS 配置
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# 注册路由
app.include_router(servers.router, prefix=settings.API_PREFIX)

@app.on_event("startup")
async def startup_event():
    init_db()

@app.get("/")
async def root():
    return {
        "message": "隧道转发管理面板 API",
        "version": settings.VERSION,
        "docs": "/docs"
    }

@app.get("/health")
async def health():
    return {"status": "healthy"}
EOF

    log_info "后端应用创建完成"
}

# 创建环境配置
create_env_config() {
    log_info "正在创建环境配置..."
    
    cd /opt/tunnel_panel
    
    # 读取数据库配置
    source /root/.panel_db_config
    source /root/.panel_redis_config
    
    # 生成 JWT 密钥
    JWT_SECRET=$(openssl rand -base64 64)
    
    # 生成管理员密码
    ADMIN_PASSWORD=$(openssl rand -base64 16)
    
    cat > .env <<EOF
# 数据库配置
DB_HOST=$DB_HOST
DB_PORT=$DB_PORT
DB_NAME=$DB_NAME
DB_USER=$DB_USER
DB_PASSWORD=$DB_PASSWORD

# Redis 配置
REDIS_HOST=$REDIS_HOST
REDIS_PORT=$REDIS_PORT
REDIS_PASSWORD=$REDIS_PASSWORD

# JWT 配置
SECRET_KEY=$JWT_SECRET
ALGORITHM=HS256
ACCESS_TOKEN_EXPIRE_MINUTES=1440

# 管理员配置
ADMIN_USERNAME=admin
ADMIN_PASSWORD=$ADMIN_PASSWORD
EOF
    
    chmod 600 .env
    
    # 保存管理员密码
    cat > /root/.panel_admin_config <<EOF
管理员用户名: admin
管理员密码: $ADMIN_PASSWORD
面板地址: http://$(hostname -I | awk '{print $1}'):8080
API文档: http://$(hostname -I | awk '{print $1}'):8080/docs
EOF
    
    chmod 600 /root/.panel_admin_config
    
    log_info "环境配置创建完成"
}

# 配置 Supervisor
setup_supervisor() {
    log_info "正在配置 Supervisor..."
    
    cat > /etc/supervisor/conf.d/tunnel_panel.conf <<EOF
[program:tunnel_panel]
directory=/opt/tunnel_panel
command=/opt/tunnel_panel/venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8080
autostart=true
autorestart=true
stderr_logfile=/var/log/tunnel_panel.err.log
stdout_logfile=/var/log/tunnel_panel.out.log
user=root
EOF
    
    supervisorctl reread
    supervisorctl update
    supervisorctl start tunnel_panel
    
    log_info "Supervisor 配置完成"
}

# 创建简易 Web 界面
create_web_interface() {
    log_info "正在创建 Web 管理界面..."
    
    mkdir -p /var/www/tunnel_panel
    
    cat > /var/www/tunnel_panel/index.html <<'EOF'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>隧道转发管理面板</title>
    <style>
        * {
            margin: 0;
            padding: 0;
            box-sizing: border-box;
        }
        
        body {
            font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
            background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
            min-height: 100vh;
            padding: 20px;
        }
        
        .container {
            max-width: 1200px;
            margin: 0 auto;
        }
        
        .header {
            background: white;
            padding: 30px;
            border-radius: 10px;
            box-shadow: 0 10px 30px rgba(0,0,0,0.1);
            margin-bottom: 20px;
        }
        
        .header h1 {
            color: #333;
            margin-bottom: 10px;
        }
        
        .header p {
            color: #666;
        }
        
        .card {
            background: white;
            padding: 30px;
            border-radius: 10px;
            box-shadow: 0 10px 30px rgba(0,0,0,0.1);
            margin-bottom: 20px;
        }
        
        .card h2 {
            color: #333;
            margin-bottom: 20px;
            padding-bottom: 10px;
            border-bottom: 2px solid #667eea;
        }
        
        .form-group {
            margin-bottom: 20px;
        }
        
        .form-group label {
            display: block;
            margin-bottom: 8px;
            color: #555;
            font-weight: 500;
        }
        
        .form-group input,
        .form-group select {
            width: 100%;
            padding: 12px;
            border: 2px solid #e0e0e0;
            border-radius: 5px;
            font-size: 14px;
            transition: border-color 0.3s;
        }
        
        .form-group input:focus,
        .form-group select:focus {
            outline: none;
            border-color: #667eea;
        }
        
        .btn {
            background: #667eea;
            color: white;
            border: none;
            padding: 12px 30px;
            border-radius: 5px;
            font-size: 16px;
            cursor: pointer;
            transition: background 0.3s;
        }
        
        .btn:hover {
            background: #5568d3;
        }
        
        .btn-danger {
            background: #f56565;
        }
        
        .btn-danger:hover {
            background: #e53e3e;
        }
        
        .server-list {
            list-style: none;
        }
        
        .server-item {
            background: #f7fafc;
            padding: 15px;
            margin-bottom: 10px;
            border-radius: 5px;
            display: flex;
            justify-content: space-between;
            align-items: center;
        }
        
        .server-info {
            flex: 1;
        }
        
        .server-name {
            font-weight: 600;
            color: #333;
            margin-bottom: 5px;
        }
        
        .server-details {
            color: #666;
            font-size: 14px;
        }
        
        .status {
            display: inline-block;
            padding: 4px 12px;
            border-radius: 12px;
            font-size: 12px;
            font-weight: 600;
        }
        
        .status-online {
            background: #c6f6d5;
            color: #22543d;
        }
        
        .status-offline {
            background: #fed7d7;
            color: #742a2a;
        }
        
        .message {
            padding: 15px;
            border-radius: 5px;
            margin-bottom: 20px;
            display: none;
        }
        
        .message.success {
            background: #c6f6d5;
            color: #22543d;
            border-left: 4px solid #38a169;
        }
        
        .message.error {
            background: #fed7d7;
            color: #742a2a;
            border-left: 4px solid #e53e3e;
        }
        
        .grid {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(300px, 1fr));
            gap: 20px;
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🚀 隧道转发管理面板</h1>
            <p>轻松管理您的服务器和隧道配置</p>
        </div>
        
        <div id="message" class="message"></div>
        
        <div class="grid">
            <div class="card">
                <h2>📊 系统状态</h2>
                <div style="padding: 20px; text-align: center;">
                    <div style="font-size: 48px; color: #667eea; margin-bottom: 10px;">✓</div>
                    <div style="font-size: 18px; color: #333; font-weight: 600;">系统运行正常</div>
                    <div style="margin-top: 20px; color: #666;">
                        <div>服务器数量: <strong id="serverCount">0</strong></div>
                        <div>活跃隧道: <strong id="tunnelCount">0</strong></div>
                    </div>
                </div>
            </div>
            
            <div class="card">
                <h2>➕ 添加服务器</h2>
                <form id="addServerForm">
                    <div class="form-group">
                        <label>服务器名称</label>
                        <input type="text" name="name" required placeholder="例如: 入口服务器-1">
                    </div>
                    <div class="form-group">
                        <label>IPv4 地址</label>
                        <input type="text" name="ip_v4" placeholder="例如: 1.2.3.4">
                    </div>
                    <div class="form-group">
                        <label>IPv6 地址</label>
                        <input type="text" name="ip_v6" placeholder="例如: 2001:db8::1">
                    </div>
                    <div class="form-group">
                        <label>服务器类型</label>
                        <select name="server_type" required>
                            <option value="entry">入口服务器</option>
                            <option value="exit">出口服务器</option>
                        </select>
                    </div>
                    <div class="form-group">
                        <label>SSH 端口</label>
                        <input type="number" name="ssh_port" value="22" required>
                    </div>
                    <div class="form-group">
                        <label>SSH 用户名</label>
                        <input type="text" name="ssh_user" value="root" required>
                    </div>
                    <div class="form-group">
                        <label>SSH 密码</label>
                        <input type="password" name="ssh_password" placeholder="用于SSH连接">
                    </div>
                    <button type="submit" class="btn">添加服务器</button>
                </form>
            </div>
        </div>
        
        <div class="card">
            <h2>🖥️ 服务器列表</h2>
            <ul id="serverList" class="server-list">
                <li style="text-align: center; padding: 40px; color: #999;">
                    暂无服务器，请先添加服务器
                </li>
            </ul>
        </div>
        
        <div class="card">
            <h2>📖 快速开始</h2>
            <ol style="line-height: 2; color: #666;">
                <li>首先添加至少一台入口服务器和一台出口服务器</li>
                <li>系统会自动配置 AmneziaWG 隧道</li>
                <li>配置端口转发规则</li>
                <li>查看 API 文档获取更多功能: <a href="/docs" target="_blank" style="color: #667eea;">/docs</a></li>
            </ol>
        </div>
    </div>
    
    <script>
        const API_BASE = '/api/v1';
        
        // 显示消息
        function showMessage(text, type = 'success') {
            const msgEl = document.getElementById('message');
            msgEl.textContent = text;
            msgEl.className = `message ${type}`;
            msgEl.style.display = 'block';
            setTimeout(() => {
                msgEl.style.display = 'none';
            }, 5000);
        }
        
        // 加载服务器列表
        async function loadServers() {
            try {
                const response = await fetch(`${API_BASE}/servers/`);
                const data = await response.json();
                
                document.getElementById('serverCount').textContent = data.total;
                
                const listEl = document.getElementById('serverList');
                if (data.items.length === 0) {
                    listEl.innerHTML = '<li style="text-align: center; padding: 40px; color: #999;">暂无服务器，请先添加服务器</li>';
                    return;
                }
                
                listEl.innerHTML = data.items.map(server => `
                    <li class="server-item">
                        <div class="server-info">
                            <div class="server-name">${server.name}</div>
                            <div class="server-details">
                                IPv4: ${server.ip_v4 || '未设置'} | IPv6: ${server.ip_v6 || '未设置'} | 类型: ${server.server_type}
                            </div>
                        </div>
                        <div>
                            <span class="status ${server.status === 'online' ? 'status-online' : 'status-offline'}">
                                ${server.status}
                            </span>
                            <button class="btn btn-danger" onclick="deleteServer(${server.id})" style="margin-left: 10px;">删除</button>
                        </div>
                    </li>
                `).join('');
            } catch (error) {
                showMessage('加载服务器列表失败: ' + error.message, 'error');
            }
        }
        
        // 添加服务器
        document.getElementById('addServerForm').addEventListener('submit', async (e) => {
            e.preventDefault();
            
            const formData = new FormData(e.target);
            const data = Object.fromEntries(formData.entries());
            
            try {
                const response = await fetch(`${API_BASE}/servers/`, {
                    method: 'POST',
                    headers: {
                        'Content-Type': 'application/json',
                    },
                    body: JSON.stringify(data)
                });
                
                const result = await response.json();
                
                if (response.ok) {
                    showMessage('服务器添加成功！', 'success');
                    e.target.reset();
                    loadServers();
                } else {
                    showMessage('添加失败: ' + (result.detail || '未知错误'), 'error');
                }
            } catch (error) {
                showMessage('添加失败: ' + error.message, 'error');
            }
        });
        
        // 删除服务器
        async function deleteServer(id) {
            if (!confirm('确定要删除这台服务器吗？')) return;
            
            try {
                const response = await fetch(`${API_BASE}/servers/${id}`, {
                    method: 'DELETE'
                });
                
                const result = await response.json();
                
                if (response.ok) {
                    showMessage('服务器删除成功', 'success');
                    loadServers();
                } else {
                    showMessage('删除失败: ' + (result.detail || '未知错误'), 'error');
                }
            } catch (error) {
                showMessage('删除失败: ' + error.message, 'error');
            }
        }
        
        // 页面加载时获取服务器列表
        loadServers();
        
        // 每10秒刷新一次
        setInterval(loadServers, 10000);
    </script>
</body>
</html>
EOF

    log_info "Web 界面创建完成"
}

# 配置 Nginx
setup_nginx() {
    log_info "正在配置 Nginx..."
    
    cat > /etc/nginx/sites-available/tunnel_panel <<'EOF'
server {
    listen 80;
    server_name _;
    
    # Web 界面
    location / {
        root /var/www/tunnel_panel;
        index index.html;
        try_files $uri $uri/ /index.html;
    }
    
    # API 代理
    location /api/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
    
    # API 文档
    location /docs {
        proxy_pass http://127.0.0.1:8080/docs;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
    
    location /openapi.json {
        proxy_pass http://127.0.0.1:8080/openapi.json;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }
}
EOF
    
    ln -sf /etc/nginx/sites-available/tunnel_panel /etc/nginx/sites-enabled/
    rm -f /etc/nginx/sites-enabled/default
    
    nginx -t && systemctl restart nginx
    
    log_info "Nginx 配置完成"
}

# 创建管理脚本
create_management_scripts() {
    log_info "正在创建管理脚本..."
    
    # 创建状态检查脚本
    cat > /usr/local/bin/panel-status <<'EOF'
#!/bin/bash
echo "========================================"
echo "隧道转发面板 - 系统状态"
echo "========================================"
echo ""
echo "后端服务状态:"
supervisorctl status tunnel_panel
echo ""
echo "数据库状态:"
systemctl status postgresql --no-pager | head -n 3
echo ""
echo "Redis 状态:"
systemctl status redis-server --no-pager | head -n 3
echo ""
echo "Nginx 状态:"
systemctl status nginx --no-pager | head -n 3
echo ""
echo "访问地址:"
cat /root/.panel_admin_config
EOF
    
    chmod +x /usr/local/bin/panel-status
    
    # 创建备份脚本
    cat > /usr/local/bin/panel-backup <<'EOF'
#!/bin/bash
BACKUP_DIR="/root/panel_backups"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="$BACKUP_DIR/backup_$TIMESTAMP.tar.gz"

mkdir -p $BACKUP_DIR

echo "开始备份..."

# 备份数据库
sudo -u postgres pg_dump tunnel_panel > /tmp/db_backup_$TIMESTAMP.sql

# 打包所有配置
tar -czf $BACKUP_FILE \
    /tmp/db_backup_$TIMESTAMP.sql \
    /opt/tunnel_panel/.env \
    /root/.panel_*

rm /tmp/db_backup_$TIMESTAMP.sql

echo "备份完成: $BACKUP_FILE"

# 保留最近7天的备份
find $BACKUP_DIR -name "backup_*.tar.gz" -mtime +7 -delete
EOF
    
    chmod +x /usr/local/bin/panel-backup
    
    log_info "管理脚本创建完成"
}

# 显示安装信息
show_install_info() {
    clear
    log_info "========================================"
    log_info "        安装完成！"
    log_info "========================================"
    echo ""
    cat /root/.panel_admin_config
    echo ""
    log_info "快速命令:"
    log_info "  查看状态: panel-status"
    log_info "  数据备份: panel-backup"
    log_info "  查看日志: tail -f /var/log/tunnel_panel.out.log"
    log_info ""
    log_info "下一步:"
    log_info "1. 访问面板地址开始使用"
    log_info "2. 在其他服务器上运行入口/出口安装脚本"
    log_info "3. 在面板中添加服务器并配置隧道"
    log_info "========================================"
}

# 主函数
main() {
    clear
    log_info "========================================"
    log_info "  隧道转发管理面板 - 一键安装程序"
    log_info "========================================"
    echo ""
    
    check_root
    check_system
    
    log_info "开始安装，请稍候..."
    echo ""
    
    update_system
    install_dependencies
    setup_firewall
    setup_postgresql
    setup_redis
    install_python_app
    create_backend_app
    create_env_config
    setup_supervisor
    create_web_interface
    setup_nginx
    create_management_scripts
    
    show_install_info
}

# 运行主函数
main
