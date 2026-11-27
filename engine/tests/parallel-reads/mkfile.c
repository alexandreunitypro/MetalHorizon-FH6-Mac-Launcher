#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
int main(int argc, char **argv)
{
    int fd = open(argv[1], O_WRONLY | O_CREAT | O_TRUNC, 0644); size_t n = (size_t)atoi(argv[2]) << 30, chunk = 8 << 20;
    char *buf = malloc(chunk); fcntl(fd, F_NOCACHE, 1);
    for (size_t i = 0; i < chunk; i++) buf[i] = (char)(i * 2654435761u >> 13);
    for (size_t done = 0; done < n; done += chunk) { buf[0] = (char)done; write(fd, buf, chunk); }
    close(fd); return 0;
}
