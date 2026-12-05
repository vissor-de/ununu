// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vissor

// removefile(3) for Swift. The macOS 27 SDK exports it as Darwin.C.removefile, but the macOS 26 SDK has the header
// without a module, so Swift cannot see it there. This module makes it visible with both.
#include <removefile.h>
