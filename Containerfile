# MerlOS: Fedora Kinoite with the four components from https://github.com/merl-os.
# Built with scripts/dev.sh image; scripts/dev.sh packages leaves the packages in build/rpms first.
ARG BASE_IMAGE=quay.io/fedora-ostree-desktops/kinoite:45
FROM ${BASE_IMAGE}

ARG VERSION=dev
ARG REVISION=unknown

COPY rootfs/ /
RUN --mount=type=bind,source=build/rpms,target=/run/rpms \
    --mount=type=bind,source=scripts/install.sh,target=/run/install.sh \
    --mount=type=bind,source=scripts/policy.json,target=/run/policy.json \
    --mount=type=tmpfs,target=/tmp \
    /run/install.sh "${VERSION}" "${REVISION}"

LABEL containers.bootc=1 \
      org.opencontainers.image.title="MerlOS" \
      org.opencontainers.image.description="Fedora Kinoite with the look of Windows 11 and a focus on security" \
      org.opencontainers.image.source="https://github.com/merl-os/merlon-os" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${REVISION}"

RUN bootc container lint --fatal-warnings
