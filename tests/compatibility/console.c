/* Build this application once. Both systems must print the same text and return 37. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

void entry(void) {
    static const char message[] = "Core X / Win64 console OK\r\n";
    DWORD bytes = 0;
    HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE);
    if (!WriteFile(out, message, sizeof(message) - 1, &bytes, NULL) ||
        bytes != sizeof(message) - 1) {
        ExitProcess(1);
    }
    ExitProcess(37);
}
