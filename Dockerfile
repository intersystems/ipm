ARG BASE=containers.intersystems.com/intersystems/iris-community:2026.1

FROM ${BASE}

ARG REGISTRY=https://pm.community.intersystems.com

RUN --mount=type=bind,src=.,dst=/home/irisowner/zpm/ \
    iris start iris && \
    iris session IRIS < /home/irisowner/zpm/iris.script && \
    iris stop iris quietly

# Integration tests export Python dependencies for several platforms with uv. pip before 23.0.1 ignores the variable.
RUN PIP_BREAK_SYSTEM_PACKAGES=1 python3 -m pip install --user uv
