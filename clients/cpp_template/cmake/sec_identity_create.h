// macOS has had SecIdentityCreate since 10.12, but Xcode declares it only from
// 26 on. IXWebSocket calls it, so an older Xcode needs the declaration.
// CMakeLists.txt puts this before the file that calls it when the SDK lacks it.
#pragma once

#include <Security/Security.h>

extern "C" SecIdentityRef SecIdentityCreate(CFAllocatorRef allocator,
                                            SecCertificateRef certificate,
                                            SecKeyRef privateKey);
