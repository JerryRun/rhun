// The static C runtime initializes C++ before entering the assembly application.
#include <stddef.h>

extern size_t g_argc;
extern char **g_argv, **g_envp;
extern int rhun_main(void);

int main(int argc, char **argv, char **envp) {
    g_argc = argc;
    g_argv = argv;
    g_envp = envp;
    return rhun_main();
}
