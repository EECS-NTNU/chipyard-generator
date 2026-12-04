FROM docker.io/library/eclipse-temurin:17-jdk-jammy AS sbt-dist
COPY project/build.properties /tmp/build.properties
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && sbt_version="$(sed -n 's/^sbt.version=//p' /tmp/build.properties)" \
    && curl -fsSL "https://github.com/sbt/sbt/releases/download/v${sbt_version}/sbt-${sbt_version}.tgz" -o /tmp/sbt.tgz \
    && tar -xzf /tmp/sbt.tgz -C /opt \
    && rm /tmp/sbt.tgz

FROM sbt-dist AS generator-build
WORKDIR /build
ENV PATH="/opt/sbt/bin:${PATH}"
ENV JDK_JAVA_OPTIONS="-Dsbt.repository.config=/opt/presolve/sbt-repositories -Dsbt.override.build.repos=true -Dsbt.server.autostart=false"
COPY containers/sbt-repositories /opt/presolve/sbt-repositories
COPY build.sbt ./
COPY project/build.properties project/build.properties
RUN mkdir -p cli plugin resolver \
    && sbt -batch update
COPY cli/presolve cli/presolve
COPY cli/presolve-chipyard cli/presolve-chipyard
COPY cli/src/ cli/src/
COPY plugin/src/main/ plugin/src/main/
COPY resolver/src/main/ resolver/src/main/
RUN sbt -batch publishLocal cli/stage

FROM generator-build AS workspace-ci
RUN apt-get update \
    && apt-get install -y --no-install-recommends git \
    && rm -rf /var/lib/apt/lists/*
COPY resolver/src/test/ resolver/src/test/
ENV PATH="/build/cli/target/stage:${PATH}"

FROM sbt-dist AS chipyard-conda
ARG MINIFORGE_VERSION=25.3.1-0
RUN test "$(uname -m)" = x86_64 \
    && apt-get update \
    && apt-get install -y --no-install-recommends bzip2 file g++ git make patch xz-utils \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL "https://github.com/conda-forge/miniforge/releases/download/${MINIFORGE_VERSION}/Miniforge3-${MINIFORGE_VERSION}-Linux-x86_64.sh" -o /tmp/miniforge.sh \
    && bash /tmp/miniforge.sh -b -p /opt/miniforge \
    && rm /tmp/miniforge.sh
ENV CONDA_EXE=/opt/miniforge/bin/conda
ENV PATH="/opt/miniforge/bin:${PATH}"

FROM chipyard-conda AS chipyard-toolchain
COPY cli/src/main/resources/chipyard-revision /tmp/chipyard-revision
WORKDIR /opt/chipyard
RUN git init \
    && git remote add origin https://github.com/ucb-bar/chipyard.git \
    && git fetch --depth=1 origin "$(cat /tmp/chipyard-revision)" \
    && git checkout --detach FETCH_HEAD \
    && ./build-setup.sh riscv-tools --skip-submodules --skip-ctags --skip 5 --skip-firesim --skip-marshal --skip-clean \
    && test -f .conda-env/riscv-tools/lib/libfesvr.a \
    && .conda-env/bin/java -version 2>&1 | grep -E 'version "20[."]' \
    && .conda-env/bin/verilator --version | grep -E '^Verilator 5\.022([[:space:]]|$)' \
    && .conda-env/riscv-tools/bin/firtool --version | grep -E 'CIRCT firtool-1\.75\.0([[:space:]]|$)'

FROM chipyard-toolchain AS chipyard-dev-checkout
RUN git clone --depth=1 file:///opt/chipyard /tmp/chipyard-checkout \
    && git -C /tmp/chipyard-checkout remote set-url origin "$(git remote get-url origin)"

FROM mcr.microsoft.com/devcontainers/java:17-bookworm AS dev
USER root
RUN apt-get update \
    && apt-get install -y --no-install-recommends g++ gdb git guestmount make openssh-client \
    && rm -rf /var/lib/apt/lists/*
COPY --from=sbt-dist /opt/sbt /opt/sbt
COPY --from=generator-build /build/cli/target/stage/ /opt/presolve/
COPY --from=generator-build --chown=vscode:vscode /root/.ivy2/local/ /home/vscode/.ivy2/local/
COPY --from=chipyard-conda /opt/miniforge/ /opt/miniforge/
COPY --from=chipyard-toolchain /opt/chipyard/.conda-env/ /opt/chipyard/.conda-env/
COPY --from=chipyard-dev-checkout --chown=vscode:vscode /tmp/chipyard-checkout/ /home/vscode/chipyard/
ENV PATH="/opt/presolve:/opt/sbt/bin:/opt/miniforge/bin:${PATH}" \
    CONDA_EXE=/opt/miniforge/bin/conda \
    CHIPYARD_TOOLCHAIN_PREFIX=/home/vscode/chipyard/.conda-env
RUN chmod a+x /opt/presolve/presolve
USER vscode
# Keep the Conda installation at its original prefix and the FireMarshal checkout writable.
RUN ln -s /opt/chipyard/.conda-env "$CHIPYARD_TOOLCHAIN_PREFIX" \
    && presolve --help > /dev/null \
    && git -C /home/vscode/chipyard rev-parse --verify HEAD \
    && gdb --version \
    && bash -c 'source /opt/miniforge/etc/profile.d/conda.sh && conda activate "$CHIPYARD_TOOLCHAIN_PREFIX" \
        && java -version && verilator --version && "$CONDA_PREFIX/riscv-tools/bin/firtool" --version'

FROM chipyard-conda AS acceptance-ci
RUN apt-get update \
    && apt-get install -y --no-install-recommends jq python3-yaml unzip \
    && rm -rf /var/lib/apt/lists/*
COPY cli/src/main/resources/chipyard-revision /tmp/chipyard-revision
COPY tests/acceptance/install-toolchain.sh /tmp/install-acceptance-toolchain.sh
RUN bash /tmp/install-acceptance-toolchain.sh /opt/chipyard/.conda-env /tmp/chipyard-revision
COPY --from=generator-build /build/cli/target/stage/ /opt/presolve/
COPY --from=generator-build /root/.ivy2/local/ /opt/presolve/ivy-local/
COPY containers/sbt-repositories /opt/presolve/sbt-repositories
RUN chmod a+x /opt/presolve/presolve
ENV PATH="/opt/presolve:/opt/sbt/bin:${PATH}" \
    HOME=/work/home \
    XDG_CACHE_HOME=/work/cache \
    CHIPYARD_TOOLCHAIN_PREFIX=/opt/chipyard/.conda-env \
    REPO_ROOT=/repo \
    ACCEPTANCE_WORK=/work \
    ACCEPTANCE_BUILD_JOBS=2 \
    SLURM_CPUS_PER_TASK=2 \
    JDK_JAVA_OPTIONS="-Duser.home=/work/home -Dsbt.repository.config=/opt/presolve/sbt-repositories -Dsbt.override.build.repos=true -Dsbt.server.autostart=false -XX:ActiveProcessorCount=2"
WORKDIR /work

FROM chipyard-conda AS runtime
RUN apt-get update \
    && apt-get install -y --no-install-recommends openssh-client \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir /cache /share /workspace \
    && chown 1000:1000 /cache /share /workspace
COPY --from=generator-build /build/cli/target/stage/ /opt/presolve/
COPY --from=generator-build /root/.ivy2/local/ /opt/presolve/ivy-local/
COPY cli/src/main/resources/chipyard-revision /opt/presolve/chipyard-revision
COPY containers/setup-shared-toolchain.sh /opt/presolve/setup-shared-toolchain.sh
COPY containers/sbt-repositories /opt/presolve/sbt-repositories
RUN chmod a+x /opt/presolve/setup-shared-toolchain.sh
ENV PATH="/opt/presolve:/opt/sbt/bin:${PATH}" \
    HOME=/cache \
    XDG_CACHE_HOME=/cache \
    XDG_DATA_HOME=/share \
    CONDA_PKGS_DIRS=/cache/conda/pkgs \
    TMPDIR=/cache/tmp \
    JDK_JAVA_OPTIONS="-Duser.home=/cache -Dsbt.repository.config=/opt/presolve/sbt-repositories -Dsbt.override.build.repos=true -Dsbt.server.autostart=false"
WORKDIR /workspace
USER 1000:1000
ENTRYPOINT ["/opt/presolve/presolve"]
CMD ["--help"]
