#!/bin/bash

docker build --build-arg UID=$(id -u) --build-arg GID=$(id -g) --tag morse/v1 .
