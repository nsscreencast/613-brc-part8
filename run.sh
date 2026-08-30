#!/bin/bash

swift build -c release

time .build/release/1brc $INPUT_FILE
