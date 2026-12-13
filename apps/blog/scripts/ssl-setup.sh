#!/bin/bash

# SSL 인증서 설정 스크립트
# EC2에서 실행: sudo bash scripts/ssl-setup.sh

set -e

echo "🔒 Starting SSL certificate setup..."

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 변수
DOMAIN="byeoung.dev"
SUBDOMAINS="www.byeoung.dev resume.byeoung.dev"
APP_DIR="/home/ubuntu/blog/apps/blog"
SSL_DIR="$APP_DIR/nginx/ssl"

# SSL 디렉토리 생성
echo -e "${YELLOW}📁 Creating SSL directory...${NC}"
mkdir -p $SSL_DIR

# Certbot 설치 확인
if ! command -v certbot &> /dev/null; then
    echo -e "${RED}❌ Certbot is not installed!${NC}"
    echo -e "${YELLOW}Installing Certbot...${NC}"
    apt update
    apt install -y certbot
fi

# 기존 컨테이너 중지 (80 포트 사용을 위해)
echo -e "${YELLOW}🐳 Stopping Docker containers...${NC}"
cd $APP_DIR
docker-compose down || true

# SSL 인증서 발급
echo -e "${YELLOW}🔒 Generating SSL certificate...${NC}"
certbot certonly --standalone \
    -d $DOMAIN \
    -d www.$DOMAIN \
    -d resume.$DOMAIN \
    --non-interactive \
    --agree-tos \
    --email qudcks4885@naver.com \
    --preferred-challenges http

# 인증서 확인
if [ ! -f "/etc/letsencrypt/live/$DOMAIN/fullchain.pem" ]; then
    echo -e "${RED}❌ SSL certificate generation failed!${NC}"
    exit 1
fi

echo -e "${GREEN}✅ SSL certificate generated successfully!${NC}"

# 인증서 복사 (live/ 아래 pem은 심볼릭 링크라 -L로 실파일을 복사)
echo -e "${YELLOW}📋 Copying SSL certificates...${NC}"
cp -L /etc/letsencrypt/live/$DOMAIN/fullchain.pem $SSL_DIR/
cp -L /etc/letsencrypt/live/$DOMAIN/privkey.pem $SSL_DIR/

# 권한 설정
chown -R ubuntu:ubuntu $SSL_DIR
chmod 644 $SSL_DIR/fullchain.pem
chmod 600 $SSL_DIR/privkey.pem

echo -e "${GREEN}✅ SSL certificates copied to $SSL_DIR${NC}"

# 자동 갱신 설정
# certbot 패키지의 certbot.timer가 renew를 실행한다.
# standalone 갱신은 blog-nginx가 80포트를 잡고 있으면 실패하므로
# pre에서 컨테이너를 멈추고, deploy에서 인증서를 복사한 뒤, post에서 다시 시작한다.
echo -e "${YELLOW}⏰ Setting up automatic renewal hooks...${NC}"

HOOK_DIR="/etc/letsencrypt/renewal-hooks"
mkdir -p "$HOOK_DIR/pre" "$HOOK_DIR/deploy" "$HOOK_DIR/post"

cat > "$HOOK_DIR/pre/stop-blog-nginx.sh" << 'EOF'
#!/bin/bash
# standalone 갱신이 80포트를 쓰도록 blog-nginx를 멈춘다.
docker stop blog-nginx
EOF

cat > "$HOOK_DIR/deploy/copy-blog-certs.sh" << EOF
#!/bin/bash
# 갱신된 인증서를 nginx가 읽는 경로로 복사한다.
set -e
cp -L /etc/letsencrypt/live/${DOMAIN}/fullchain.pem ${SSL_DIR}/
cp -L /etc/letsencrypt/live/${DOMAIN}/privkey.pem ${SSL_DIR}/
chown ubuntu:ubuntu ${SSL_DIR}/fullchain.pem ${SSL_DIR}/privkey.pem
chmod 600 ${SSL_DIR}/privkey.pem
EOF

cat > "$HOOK_DIR/post/start-blog-nginx.sh" << 'EOF'
#!/bin/bash
# 갱신이 끝나면 blog-nginx를 다시 시작한다.
docker start blog-nginx
EOF

chmod 755 \
    "$HOOK_DIR/pre/stop-blog-nginx.sh" \
    "$HOOK_DIR/deploy/copy-blog-certs.sh" \
    "$HOOK_DIR/post/start-blog-nginx.sh"

systemctl enable --now certbot.timer

echo -e "${GREEN}✅ Automatic renewal configured (certbot.timer)!${NC}"

# 인증서 정보 출력
echo -e "${YELLOW}📊 Certificate information:${NC}"
certbot certificates

# 컨테이너 재시작
echo -e "${YELLOW}🐳 Starting Docker containers...${NC}"
cd /home/ubuntu/blog
docker-compose up -d

echo -e "${GREEN}✨ SSL setup completed successfully!${NC}"
echo -e "${YELLOW}📝 Certificate locations:${NC}"
echo -e "  - Fullchain: $SSL_DIR/fullchain.pem"
echo -e "  - Private Key: $SSL_DIR/privkey.pem"
echo -e "${YELLOW}🔄 Auto-renewal: certbot.timer + /etc/letsencrypt/renewal-hooks (pre/deploy/post)${NC}"
echo -e "${YELLOW}🔍 Test renewal: sudo certbot renew --dry-run${NC}"
