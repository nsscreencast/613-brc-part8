#!/usr/bin/env python3
#
#  Copyright 2023 The original authors
#
#  Licensed under the Apache License, Version 2.0 (the "License");
#  you may not use this file except in compliance with the License.
#  You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
#  Unless required by applicable law or agreed to in writing, software
#  distributed under the License is distributed on an "AS IS" BASIS,
#  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#  See the License for the specific language governing permissions and
#  limitations under the License.
#

# Based on https://github.com/gunnarmorling/1brc/blob/main/src/main/java/dev/morling/onebrc/CreateMeasurements.java

import os
import sys
import random
import time


def check_args(file_args):
    """
    Sanity checks out input and prints out usage if input is not a positive integer
    """
    try:
        if len(file_args) != 2 or int(file_args[1]) <= 0:
            raise Exception()
    except:
        print("Usage:  create_measurements.sh <positive integer number of records to create>")
        print("        You can use underscore notation for large number of records.")
        print("        For example:  1_000_000_000 for one billion")
        exit()


def build_weather_stations():
    """
    Grabs the weather station names and per-station mean temperatures from
    weather_stations.csv. Dedups by name, keeping the first occurrence.
    Returns a list of (name, mean_temp) tuples.
    """
    seen = {}
    with open('weather_stations.csv', 'r') as file:
        for line in file:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            name, _, temp = line.partition(';')
            if name and name not in seen:
                seen[name] = float(temp)
    return list(seen.items())


def convert_bytes(num):
    """
    Convert bytes to a human-readable format (e.g., KiB, MiB, GiB)
    """
    for x in ['bytes', 'KiB', 'MiB', 'GiB']:
        if num < 1024.0:
            return "%3.1f %s" % (num, x)
        num /= 1024.0


def format_elapsed_time(seconds):
    """
    Format elapsed time in a human-readable format
    """
    if seconds < 60:
        return f"{seconds:.3f} seconds"
    elif seconds < 3600:
        minutes, seconds = divmod(seconds, 60)
        return f"{int(minutes)} minutes {int(seconds)} seconds"
    else:
        hours, remainder = divmod(seconds, 3600)
        minutes, seconds = divmod(remainder, 60)
        if minutes == 0:
            return f"{int(hours)} hours {int(seconds)} seconds"
        else:
            return f"{int(hours)} hours {int(minutes)} minutes {int(seconds)} seconds"


def estimate_file_size(weather_stations, num_rows_to_create):
    """
    Tries to estimate how large a file the test data will be
    """
    max_string = float('-inf')
    min_string = float('inf')
    per_record_size = 0

    for name, _ in weather_stations:
        if len(name) > max_string:
            max_string = len(name)
        if len(name) < min_string:
            min_string = len(name)
        per_record_size = ((max_string + min_string * 2) + len(",-123.4")) / 2

    total_file_size = num_rows_to_create * per_record_size
    human_file_size = convert_bytes(total_file_size)

    return f"Estimated max file size is:  {human_file_size}.\nTrue size is probably much smaller (around half)."


def build_test_data(weather_stations, num_rows_to_create):
    """
    Generates and writes to file the requested length of test data.
    Per-measurement temperature is drawn from a Gaussian centered on the
    station's mean temperature with a standard deviation of 10, matching
    the reference Java implementation (CreateMeasurements.java).
    """
    start_time = time.time()
    stddev = 10.0
    stations_10k_max = random.choices(weather_stations, k=10_000)
    batch_size = 10000 # instead of writing line by line to file, process a batch of stations and put it to disk
    chunks = num_rows_to_create // batch_size
    gauss = random.gauss
    print('Building test data...')

    try:
        with open("measurements.txt", 'w') as file:
            progress = 0
            for chunk in range(chunks):

                batch = random.choices(stations_10k_max, k=batch_size)
                prepped_deviated_batch = '\n'.join([f"{name};{gauss(mean, stddev):.1f}" for name, mean in batch])
                file.write(prepped_deviated_batch + '\n')

                # Update progress bar every 1%
                if (chunk + 1) * 100 // chunks != progress:
                    progress = (chunk + 1) * 100 // chunks
                    bars = '=' * (progress // 2)
                    sys.stdout.write(f"\r[{bars:<50}] {progress}%")
                    sys.stdout.flush()
        sys.stdout.write('\n')
    except Exception as e:
        print("Something went wrong. Printing error info and exiting...")
        print(e)
        exit()

    end_time = time.time()
    elapsed_time = end_time - start_time
    file_size = os.path.getsize("measurements.txt")
    human_file_size = convert_bytes(file_size)

    print("Test data successfully written to measurements.txt")
    print(f"Actual file size:  {human_file_size}")
    print(f"Elapsed time: {format_elapsed_time(elapsed_time)}")


def main():
    """
    main program function
    """
    check_args(sys.argv)
    num_rows_to_create = int(sys.argv[1])
    weather_stations = build_weather_stations()
    print(estimate_file_size(weather_stations, num_rows_to_create))
    build_test_data(weather_stations, num_rows_to_create)
    print("Test data build complete.")


if __name__ == "__main__":
    main()
exit()
