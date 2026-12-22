/* Target arguments for the fork-server harnesses (instrument/wrapper/
 * forkserver.c and persistent.c).
 *
 * Those harnesses always call the target as "<input> /dev/null", which is
 * right for pdftotext only (jq, for example, needs ". <input>"). This file
 * gives them what the in-process harness (fuzzbiosis_harness.c) already has:
 *
 *   FUZZBIOSIS_TARGET_ARGS   arguments for the target, "@@" = input path
 *                            (default "@@ /dev/null")
 *
 * build_fuzzbiosis.sh compiles the harnesses with
 * -Dtarget_main=target_main_with_args, so they call the function below, and
 * it calls the real target_main. The instrument code itself is unchanged.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_ARGS 64
#define MAX_SPEC 4096

extern int target_main(int argc, char **argv);

int target_main_with_args(int argc, char **argv)
{
    /* Static, not malloc: the target starts with an untouched heap. */
    static char spec[MAX_SPEC];
    static char *args[MAX_ARGS + 1];
    (void)argc;

    const char *env = getenv("FUZZBIOSIS_TARGET_ARGS");
    if (!env || !*env)
        env = "@@ /dev/null";
    if (strlen(env) >= sizeof(spec))
    {
        fprintf(stderr, "ERROR: FUZZBIOSIS_TARGET_ARGS is too long\n");
        exit(EXIT_FAILURE);
    }
    strcpy(spec, env);

    /* argv[0] is the program, argv[1] the input file (from afl-fuzz's @@). */
    int n = 0;
    args[n++] = argv[0];
    char *save = NULL;
    for (char *tok = strtok_r(spec, " \t", &save); tok;
         tok = strtok_r(NULL, " \t", &save))
    {
        if (n == MAX_ARGS)
        {
            fprintf(stderr, "ERROR: too many FUZZBIOSIS_TARGET_ARGS\n");
            exit(EXIT_FAILURE);
        }
        args[n++] = strcmp(tok, "@@") ? tok : argv[1];
    }
    args[n] = NULL;

    return target_main(n, args);
}
