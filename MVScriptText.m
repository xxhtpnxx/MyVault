#import "MVScriptText.h"

// Sửa chữ trong script (từ điển khu vực / chung cư / nổi bật) — không đụng kho dữ liệu,
// dùng được cả trong SpringBoard, bảng CopyHTPN lẫn app Cài đặt.
@implementation MVScriptText

static NSRange MVDictRange(NSString *text, NSString *dict) {
    NSRange d = [text rangeOfString:[NSString stringWithFormat:@"const %@", dict]];
    if (d.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    NSRange open = [text rangeOfString:@"{" options:0 range:NSMakeRange(d.location, text.length - d.location)];
    if (open.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    NSRange close = [text rangeOfString:@"\n};" options:0 range:NSMakeRange(open.location, text.length - open.location)];
    if (close.location == NSNotFound) return NSMakeRange(NSNotFound, 0);
    return NSMakeRange(open.location, NSMaxRange(close) - open.location);   // từ "{" đến "\n};"
}

+ (NSArray<NSString *> *)keysInText:(NSString *)text dict:(NSString *)dict {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return @[];
    NSString *block = [text substringWithRange:r];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\"([^\"]+)\"\\s*:" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:block options:0 range:NSMakeRange(0, block.length)])
        [out addObject:[block substringWithRange:[m rangeAtIndex:1]]];
    return out;
}

static NSString *MVNoDia(NSString *s) {
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"D"];
    s = [[s stringByApplyingTransform:NSStringTransformStripCombiningMarks reverse:NO] lowercaseString];
    return [s stringByReplacingOccurrencesOfString:@"  " withString:@" "];
}

+ (NSString *)text:(NSString *)text addKey:(NSString *)name dict:(NSString *)dict cc:(BOOL)cc {
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length) return nil;
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return nil;
    for (NSString *k in [self keysInText:text dict:dict])
        if ([MVNoDia(k) isEqualToString:MVNoDia(name)]) return nil;              // đã có
    NSString *nd = MVNoDia(name);
    NSMutableArray *syn = [NSMutableArray array];
    [syn addObject:nd];
    if (![nd isEqualToString:name.lowercaseString]) [syn addObject:name.lowercaseString];
    if (cc) { [syn addObject:[@"chung cu " stringByAppendingString:nd]]; [syn addObject:[@"cc " stringByAppendingString:nd]]; [syn addObject:[@"toa " stringByAppendingString:nd]]; }
    else    { [syn addObject:[@"pho " stringByAppendingString:nd]]; [syn addObject:[@"ngo " stringByAppendingString:nd]]; [syn addObject:[@"duong " stringByAppendingString:nd]]; }
    return [self text:text insertKey:name dict:dict syn:syn];
}

+ (NSString *)text:(NSString *)text insertKey:(NSString *)name dict:(NSString *)dict syn:(NSArray<NSString *> *)syn {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return nil;
    for (NSString *k in [self keysInText:text dict:dict])
        if ([MVNoDia(k) isEqualToString:MVNoDia(name)]) return nil;
    NSMutableArray *q = [NSMutableArray array];
    for (NSString *s in (syn.count ? syn : @[ MVNoDia(name) ]))
        [q addObject:[NSString stringWithFormat:@"\"%@\"", [s stringByReplacingOccurrencesOfString:@"\"" withString:@""]]];
    NSString *line = [NSString stringWithFormat:@"\n    \"%@\": [%@],", [name stringByReplacingOccurrencesOfString:@"\"" withString:@""], [q componentsJoinedByString:@", "]];
    return [text stringByReplacingCharactersInRange:NSMakeRange(r.location + 1, 0) withString:line];
}

+ (NSString *)titleAreaFor:(NSString *)name inText:(NSString *)text {
    NSRange r = MVDictRange(text, @"PROJECT_TITLE_AREAS");
    if (r.location == NSNotFound) return nil;
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\"%@\"\\s*:\\s*\"([^\"]*)\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    return mm ? [text substringWithRange:[mm rangeAtIndex:1]] : nil;
}

+ (NSString *)text:(NSString *)text setTitleArea:(NSString *)area forKey:(NSString *)name {
    NSRange r = MVDictRange(text, @"PROJECT_TITLE_AREAS");
    if (r.location == NSNotFound || !area.length) return text;
    NSString *cleanName = [name stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *cleanArea = [area stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    // đã có key -> thay giá trị
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"(\"%@\"\\s*:\\s*)\"[^\"]*\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    if (mm) return [text stringByReplacingCharactersInRange:mm.range withString:[NSString stringWithFormat:@"%@\"%@\"", [text substringWithRange:[mm rangeAtIndex:1]], cleanArea]];
    NSString *line = [NSString stringWithFormat:@"\n    \"%@\": \"%@\",", cleanName, cleanArea];
    return [text stringByReplacingCharactersInRange:NSMakeRange(r.location + 1, 0) withString:line];
}

// từ điển "tên": "khu vực" (STREET_AREAS cho NC). Chưa có thì tạo ở đầu file
+ (NSString *)mapValueFor:(NSString *)name dict:(NSString *)dict inText:(NSString *)text {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return nil;
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\"%@\"\\s*:\\s*\"([^\"]*)\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    return mm ? [text substringWithRange:[mm rangeAtIndex:1]] : nil;
}
+ (NSString *)text:(NSString *)text setMapValue:(NSString *)value forKey:(NSString *)name dict:(NSString *)dict {
    if (!value.length || !name.length) return text;
    if (MVDictRange(text, dict).location == NSNotFound)
        text = [NSString stringWithFormat:@"const %@ = {\n};\n\n%@", dict, text];
    NSRange r = MVDictRange(text, dict);
    NSString *cn = [name stringByReplacingOccurrencesOfString:@"\"" withString:@""], *cv = [value stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"(\"%@\"\\s*:\\s*)\"[^\"]*\"", esc] options:0 error:nil];
    NSTextCheckingResult *mm = [re firstMatchInString:text options:0 range:r];
    if (mm) return [text stringByReplacingCharactersInRange:mm.range withString:[NSString stringWithFormat:@"%@\"%@\"", [text substringWithRange:[mm rangeAtIndex:1]], cv]];
    return [text stringByReplacingCharactersInRange:NSMakeRange(r.location + 1, 0) withString:[NSString stringWithFormat:@"\n    \"%@\": \"%@\",", cn, cv]];
}

+ (NSString *)ensureHighlightHook:(NSString *)text {
    if (![text containsString:@"function buildContent(rawInput)"]) return nil;
    NSString *t = text;
    BOOL cc = [t containsString:@"if (hasCarSlot) {"];                 // script CC
    BOOL nc = !cc && [t containsString:@"function ncBuildTitle"];      // script NC
    if (!cc && !nc) return nil;
    if (![t containsString:@"const HL_EXTRA"]) {
        NSRange f = [t rangeOfString:@"function buildContent(rawInput) {"];
        if (f.location == NSNotFound) return nil;
        NSString *decl = nc ? @"const HL_EXTRA = {\n};\nvar NC_HL_ACTIVE = [];\n\n" : @"const HL_EXTRA = {\n};\n\n";
        t = [t stringByReplacingCharactersInRange:NSMakeRange(f.location, 0) withString:decl];
    }
    if ([t containsString:@"/*HLSCAN*/"]) return t;
    if (cc) {
        NSString *anchor = @"const normClean = removeVietnamese(strippedInput);";
        if (![t containsString:anchor]) return nil;
        t = [t stringByReplacingOccurrencesOfString:anchor
                withString:[anchor stringByAppendingString:@"\n    /*HLSCAN*/ if (typeof HL_EXTRA === \"object\") { for (const k in HL_EXTRA) { for (const s of HL_EXTRA[k]) { if (normClean.includes(removeVietnamese(s))) { highlightTag = k; break; } } if (highlightTag) break; } }"]];
        t = [t stringByReplacingOccurrencesOfString:@"    if (hasCarSlot) {\n        highlightTag = \"Có Slot Oto\";"
                withString:@"    if (highlightTag) {\n        /* uu tien cum noi bat nguoi dung them */\n    } else if (hasCarSlot) {\n        highlightTag = \"Có Slot Oto\";"];
        return t;
    }
    // NC: quét rawInput -> NC_HL_ACTIVE, đẩy vào details tiêu đề (tránh lặp nếu đã có trong tên)
    NSString *scanAnchor = @"const strippedInput = stripIconsAndEmojis(rawInput);";
    NSString *pushAnchor = @"if (isElevator) details.push(\"Có Thang Máy\");";
    if (![t containsString:scanAnchor] || ![t containsString:pushAnchor]) return nil;
    t = [t stringByReplacingOccurrencesOfString:scanAnchor
            withString:[scanAnchor stringByAppendingString:@"\n    /*HLSCAN*/ NC_HL_ACTIVE = []; if (typeof HL_EXTRA === \"object\") { var _nhl = removeVietnamese(String(rawInput||\"\")); for (var _k in HL_EXTRA) { for (var _i=0;_i<HL_EXTRA[_k].length;_i++){ if(_nhl.includes(removeVietnamese(HL_EXTRA[_k][_i]))){ NC_HL_ACTIVE.push(_k); break; } } } }"]];
    t = [t stringByReplacingOccurrencesOfString:pushAnchor
            withString:[pushAnchor stringByAppendingString:@"\n    /*HLPUSH*/ (typeof NC_HL_ACTIVE!==\"undefined\"?NC_HL_ACTIVE:[]).forEach(function(h){ if(h && base.indexOf(h)===-1) details.push(h); });"]];
    return t;
}

+ (NSString *)text:(NSString *)text removeKey:(NSString *)name dict:(NSString *)dict {
    NSRange r = MVDictRange(text, dict);
    if (r.location == NSNotFound) return text;
    NSString *esc = [NSRegularExpression escapedPatternForString:name];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"\\n[ \\t]*\"%@\"\\s*:\\s*(?:\\[[^\\]]*\\]|\"[^\"]*\")\\s*,?", esc] options:0 error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:r];
    if (!m) return text;
    return [text stringByReplacingCharactersInRange:m.range withString:@""];
}

@end
