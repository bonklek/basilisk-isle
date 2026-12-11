# Throwaway runtime for one pod (POD_ISOLATION=container).
# Nothing from the host is mounted: bin/pod streams a tar of the staged files
# and a filtered pi profile on stdin, isolation/pod-entry extracts it into
# tmpfs and runs pi. The root filesystem is read-only at run time.
FROM node:22-bookworm-slim@sha256:bb1bfa8eeb0ecbb463fc52f1b689d147b73f53cc57ab6cf0d22eb27504e27070
ARG PI_VERSION=1.8.0
RUN npm install -g --no-fund --no-audit "@earendil-works/pi-coding-agent@${PI_VERSION}" \
 && npm cache clean --force \
 && groupadd -g 10001 pod && useradd -u 10001 -g pod -d /home/pod -M -s /usr/sbin/nologin pod \
 && mkdir -p /pod /home/pod && chown pod:pod /pod /home/pod
COPY pod-entry /usr/local/bin/pod-entry
ENV HOME=/home/pod PI_CODING_AGENT_DIR=/home/pod/agent NO_UPDATE_NOTIFIER=1 NPM_CONFIG_UPDATE_NOTIFIER=false
USER 10001:10001
WORKDIR /pod
ENTRYPOINT ["/usr/local/bin/pod-entry"]
