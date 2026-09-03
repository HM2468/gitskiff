#!/bin/bash

chmod 644 /etc/logrotate.d/praefect
service cron start

exec /app/bin/praefect -config /app/conf/config.praefect.toml 1>>/app/log/praefect_stdout.log 2>>/app/log/praefect_stderr.log
