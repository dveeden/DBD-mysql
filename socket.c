#ifdef _WIN32
#include "windows.h"
#include "winsock.h"
#endif

#ifndef _WIN32
#include <poll.h>
#include <errno.h>
#endif

#include <mysql.h>

/*
 * Warning: Native socket code must be outside of dbdimp.c and dbdimp.h because
 *          perl header files redefine socket function. This file must not
 *          include any perl header files!
 */

int mysql_socket_ready(my_socket fd)
{
  int retval;

#ifdef _WIN32
  /* Windows does not have poll(), so use select() instead */
  struct timeval timeout;
  fd_set fds;

  FD_ZERO(&fds);
  FD_SET(fd, &fds);

  timeout.tv_sec = 0;
  timeout.tv_usec = 0;

  retval = select(fd+1, &fds, NULL, NULL, &timeout);
#else
  struct pollfd fds;

  fds.fd = fd;
  fds.events = POLLIN;

  retval = poll(&fds, 1, 0);
#endif

  if (retval < 0) {
#ifdef _WIN32
    /* Windows does not update errno */
    return -WSAGetLastError();
#else
    return -errno;
#endif
  }

  return retval;
}

/*
 * Wait until the socket is readable or until timeout_ms milliseconds have
 * passed. Used to avoid busy looping while driving the nonblocking API.
 *
 * Returns 1 if the socket is readable, 0 on timeout and -errno on error.
 */
int mysql_socket_wait(my_socket fd, int timeout_ms)
{
  int retval;

#ifdef _WIN32
  struct timeval timeout;
  fd_set fds;

  FD_ZERO(&fds);
  FD_SET(fd, &fds);

  timeout.tv_sec = timeout_ms / 1000;
  timeout.tv_usec = (timeout_ms % 1000) * 1000;

  retval = select(fd+1, &fds, NULL, NULL, &timeout);
  if (retval < 0)
    return -WSAGetLastError();
#else
  struct pollfd fds;

  fds.fd = fd;
  fds.events = POLLIN;

  retval = poll(&fds, 1, timeout_ms);
  if (retval < 0)
    return (errno == EINTR) ? 0 : -errno;
#endif

  return retval > 0 ? 1 : 0;
}
