/* engine/patches 0020 and patches-arm64-xbox 0108: a process with no package identity gets APPMODEL_ERROR_NO_PACKAGE
 * from GetCurrentPackageFullName / FamilyName / Path, with *length left as the caller set it (Windows and CrossOver).
 * Wine set it to 0, and Microsoft's Gaming Runtime in a Steam game then stopped with E_GAMERUNTIME_GAMECONFIG_BAD_FORMAT.
 *   x86_64-w64-mingw32-clang -O1 -o unpackaged.exe unpackaged.c
 *   WINEPREFIX=<fresh prefix> <engine>/bin/wine unpackaged.exe     (from a folder with no MicrosoftGame.config)
 * Prints PASS and exits 0 when all three leave the length alone. */
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <appmodel.h>
#include <stdio.h>

static int check(const char *what, LONG (WINAPI *get)(UINT32 *, WCHAR *))
{
    UINT32 length = 1234;
    LONG status = get(&length, NULL);
    int ok = status == APPMODEL_ERROR_NO_PACKAGE && length == 1234;
    printf("%-11s status %ld, length %u: %s\n", what, status, length, ok ? "ok" : "WRONG");
    return ok;
}

int main(void)
{
    int ok = check("full name", GetCurrentPackageFullName);
    ok &= check("family name", GetCurrentPackageFamilyName);
    ok &= check("path", GetCurrentPackagePath);
    printf("%s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
