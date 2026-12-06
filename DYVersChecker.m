//Copyright 2005-2023 Dominic Yu. Some rights reserved.
//This work is licensed under the Creative Commons
//Attribution-NonCommercial-ShareAlike License. To view a copy of this
//license, visit http://creativecommons.org/licenses/by-nc-sa/2.0/ or send
//a letter to Creative Commons, 559 Nathan Abbott Way, Stanford,
//California 94305, USA.

//  Created by d on 2005.07.29.

#import "DYVersChecker.h"

void DYVersCheckForUpdateAndNotify(BOOL notify) {
	if (!notify) return;
	NSString *shortVer = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"1.6.2";
	NSAlert *alert = [[NSAlert alloc] init];
	alert.messageText = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: @"FotoViewer";
	alert.informativeText = [NSString stringWithFormat:NSLocalizedString(@"You are running FotoViewer %@ (a modern macOS fork of Phoenix Slides).", @""), shortVer];
	[alert runModal];
}
