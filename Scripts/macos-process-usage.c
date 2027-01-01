#define _DARWIN_C_SOURCE
#include <errno.h>
#include <inttypes.h>
#include <libproc.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <time.h>

static long positive_integer(const char *text, long limit) {
    char *end = NULL;
    errno = 0;
    long value = strtol(text, &end, 10);
    return errno == 0 && end != text && *end == '\0' && value > 0 && value <= limit ? value : 0;
}

static double elapsed(const struct timespec *start, const struct timespec *end) {
    return (double)(end->tv_sec - start->tv_sec) + (double)(end->tv_nsec - start->tv_nsec) / 1e9;
}

int main(int argc, char *argv[]) {
    if (argc != 3) {
        fputs("Usage: sample-macos-process.sh PID SECONDS\n", stderr);
        return 2;
    }
    const int pid = (int)positive_integer(argv[1], INT_MAX);
    const long seconds = positive_integer(argv[2], 8 * 60 * 60);
    if (pid == 0 || seconds == 0) {
        fputs("Enter a running process ID and a sampling duration of 1–28800 seconds.\n", stderr);
        return 2;
    }

    struct timespec start, end;
    struct rusage_info_v4 before, after;
    if (clock_gettime(CLOCK_MONOTONIC, &start) != 0 ||
        proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&before) != 0) {
        fputs("Could not sample the process.\n", stderr);
        return 1;
    }

    struct timespec remaining = {.tv_sec = seconds, .tv_nsec = 0};
    while (nanosleep(&remaining, &remaining) != 0) {
        if (errno != EINTR) {
            fputs("The sampling interval could not finish.\n", stderr);
            return 1;
        }
    }

    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&after) != 0 ||
        clock_gettime(CLOCK_MONOTONIC, &end) != 0 ||
        before.ri_proc_start_abstime != after.ri_proc_start_abstime ||
        before.ri_user_time > after.ri_user_time || before.ri_system_time > after.ri_system_time) {
        fputs("The sampled process stopped or changed.\n", stderr);
        return 1;
    }

    const double wall = elapsed(&start, &end);
    const double cpu = ((double)(after.ri_user_time - before.ri_user_time) +
                        (double)(after.ri_system_time - before.ri_system_time)) / 1e9;
    printf("{\"wallSeconds\":%.3f,\"cpuSeconds\":%.6f,\"oneCorePercent\":%.6f,"
           "\"startFootprintBytes\":%" PRIu64 ",\"endFootprintBytes\":%" PRIu64 "}\n",
           wall, cpu, 100 * cpu / wall, (uint64_t)before.ri_phys_footprint, (uint64_t)after.ri_phys_footprint);
    return 0;
}
