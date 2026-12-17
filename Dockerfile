FROM nginx:alpine

ARG WEB_PORT
EXPOSE ${WEB_PORT}

COPY conf/nginx.conf.template /opt/logops/nginx.conf.template
COPY web/ /usr/share/nginx/html/

# Web 服务以普通用户运行
USER nginx

# 覆盖基础镜像入口，使用我们自己的配置
ENTRYPOINT []

HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --retries=3 \
    CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_PORT}/health" || exit 1

CMD ["/bin/sh", "-ec", "test -n \"${WEB_PORT:?必须设置 WEB_PORT}\"; envsubst '${WEB_PORT}' < /opt/logops/nginx.conf.template > /tmp/nginx.conf; exec nginx -c /tmp/nginx.conf -g 'daemon off;'"]