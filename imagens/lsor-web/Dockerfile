FROM kathara/base

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends nginx \
    && rm -rf /var/lib/apt/lists/* \
    && rm -f /etc/nginx/sites-enabled/default \
    && mkdir -p /var/www/lsor /var/log/nginx

COPY site/ /var/www/lsor/
COPY lsor.conf /etc/nginx/sites-available/lsor.conf

RUN ln -sf /etc/nginx/sites-available/lsor.conf /etc/nginx/sites-enabled/lsor.conf \
    && chown -R www-data:www-data /var/www/lsor \
    && nginx -t

EXPOSE 80
