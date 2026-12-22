// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT BOOL SoraToolsSubmit(NSDictionary<NSString *, id> * _Nonnull request);
#ifdef __cplusplus
void SoraToolsStart();
void SoraToolsPump();
void SoraToolsStop();
#endif
