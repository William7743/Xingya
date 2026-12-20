#include <cerrno>
#include <fcntl.h>
#include <iostream>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv) {
    if (argc != 4) return 2;
    int fd = open(argv[1], O_RDONLY);
    const bool approvedRead = fd >= 0;
    if (fd >= 0) close(fd);
    fd = open(argv[2], O_RDONLY);
    const bool deniedRead = fd < 0 && (errno == EACCES || errno == EPERM);
    if (fd >= 0) close(fd);
    fd = open(argv[3], O_CREAT | O_WRONLY, 0600);
    const bool deniedWrite = fd < 0 && (errno == EACCES || errno == EPERM);
    if (fd >= 0) close(fd);
    pid_t child = 0;
    char binary[] = "/usr/bin/true";
    char *arguments[] = {binary, nullptr};
    const int spawned = posix_spawn(&child, binary, nullptr, nullptr, arguments, environ);
    const bool deniedExec = spawned == EPERM || spawned == EACCES;
    if (!spawned) waitpid(child, nullptr, 0);
    std::cout << "approved model read: " << approvedRead
              << "\nblocked other synthetic HOME file read: " << deniedRead
              << "\nblocked file creation: " << deniedWrite
              << "\nblocked unrelated executable: " << deniedExec << "\n";
    return approvedRead && deniedRead && deniedWrite && deniedExec ? 0 : 1;
}
