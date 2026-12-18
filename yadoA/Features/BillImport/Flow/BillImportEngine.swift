import Foundation

/// 流程要用的引擎能力：读文件、认格式、挑样本、转换、查重、预览汇总、对照表白话。
///
/// 生产环境是 `BillImportLiveEngine`，把耗时的读文件、转换、查重和汇总放到后台线程；
/// 流程测试注入假实现，不依赖真实文件和引擎细节。
protocol BillImportEngine {
    /// 读出账单文件。
    ///
    /// - Parameters:
    ///   - url: 文件选择器给的地址，可能在沙盒外。
    ///   - password: 压缩包的解压密码；没有为 nil。
    /// - Returns: 读出来的表。
    /// - Throws: `BillImportReadError`。
    func read(_ url: URL, password: String?) async throws -> BillImportTable

    /// 认微信、支付宝这类内置格式；不认识时为 nil。
    func detect(_ table: BillImportTable) async -> BillImportBuiltInMatch?

    /// 挑出发给 AI 认格式的样本（不含补救用的 `previous`）。
    func recipeRequest(
        for table: BillImportTable,
        categories: [BillImportCategoryOption],
        ledgerCurrency: String,
        locale: String
    ) async -> BillImportRecipeRequest

    /// 照对照表转换整份文件。
    func convert(
        _ table: BillImportTable,
        recipe: BillImportRecipe,
        ledgerCurrency: String,
        today: Int
    ) async -> BillImportConversion

    /// 要问 AI 定分类的名字，按出现次数从多到少。
    func categorizeItems(for conversion: BillImportConversion, recipe: BillImportRecipe) async -> [BillImportCategorizeItem]

    /// 和账本已有的收支对一遍：已记过的、开始记账日之后的。
    func reconcile(
        _ conversion: BillImportConversion,
        existing: [BillImportExistingEntry],
        calendar: Calendar
    ) async -> BillImportReconciliation

    /// 汇总出预览要用的全部数字。
    func preview(_ input: BillImportPreviewInput) async -> BillImportPreview

    /// 对照表的白话说明，认文件页显示。
    func describe(_ recipe: BillImportRecipe, table: BillImportTable) -> [BillImportRecipeLine]
}

/// 汇总预览的全部输入，对应 `BillImportPreviewBuilder.build` 的参数。
nonisolated struct BillImportPreviewInput: Sendable {
    var conversion: BillImportConversion
    var reconciliation: BillImportReconciliation
    var recipe: BillImportRecipe
    var categorized: [BillImportCategorizeResult]
    /// 用户在分类页改的，键是 `BillImportCategoryGroup.id`。
    var overrides: [String: String]
    var includesAfterStart: Bool
    var declaredTotals: BillImportDeclaredTotals?
    /// 两个方向「其他」的 key。
    var fallbackKeys: [BillImportKind: String]
    /// 账本里现有的全部分类，判断新建的分类是不是已有同名的。
    var existingCategories: [BillImportCategoryOption] = []
    /// 比较分类名用的语言。
    var locale: Locale = .current
}

/// 生产用的引擎：直接调 `Engine/` 里的纯计算函数，耗时的放到后台线程，主线程只等结果。
///
/// 引擎函数都是 `nonisolated` 的纯计算，不碰 SwiftData 和界面，可以放进 `Task.detached`。
struct BillImportLiveEngine: BillImportEngine {
    func read(_ url: URL, password: String?) async throws -> BillImportTable {
        try await Task.detached(priority: .userInitiated) {
            // 沙盒外的文件必须在安全作用域内读；输错密码重读时再申请一次
            let isAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if isAccessing { url.stopAccessingSecurityScopedResource() }
            }
            return try BillImportFileReader.read(from: url, password: password)
        }.value
    }

    func detect(_ table: BillImportTable) async -> BillImportBuiltInMatch? {
        await Task.detached(priority: .userInitiated) {
            BillImportBuiltInFormat.detect(in: table)
        }.value
    }

    func recipeRequest(
        for table: BillImportTable,
        categories: [BillImportCategoryOption],
        ledgerCurrency: String,
        locale: String
    ) async -> BillImportRecipeRequest {
        await Task.detached(priority: .userInitiated) {
            BillImportSampler.recipeRequest(
                for: table,
                categories: categories,
                ledgerCurrency: ledgerCurrency,
                locale: locale
            )
        }.value
    }

    func convert(
        _ table: BillImportTable,
        recipe: BillImportRecipe,
        ledgerCurrency: String,
        today: Int
    ) async -> BillImportConversion {
        await Task.detached(priority: .userInitiated) {
            BillImportConverter.convert(table, recipe: recipe, ledgerCurrency: ledgerCurrency, today: today)
        }.value
    }

    func categorizeItems(for conversion: BillImportConversion, recipe: BillImportRecipe) async -> [BillImportCategorizeItem] {
        await Task.detached(priority: .userInitiated) {
            BillImportSampler.categorizeItems(for: conversion, recipe: recipe)
        }.value
    }

    func reconcile(
        _ conversion: BillImportConversion,
        existing: [BillImportExistingEntry],
        calendar: Calendar
    ) async -> BillImportReconciliation {
        await Task.detached(priority: .userInitiated) {
            BillImportReconciler.reconcile(conversion, existing: existing, calendar: calendar)
        }.value
    }

    func preview(_ input: BillImportPreviewInput) async -> BillImportPreview {
        await Task.detached(priority: .userInitiated) {
            BillImportPreviewBuilder.build(
                conversion: input.conversion,
                reconciliation: input.reconciliation,
                recipe: input.recipe,
                categorized: input.categorized,
                overrides: input.overrides,
                includesAfterStart: input.includesAfterStart,
                declaredTotals: input.declaredTotals,
                fallbackKeys: input.fallbackKeys,
                existingCategories: input.existingCategories,
                locale: input.locale
            )
        }.value
    }

    func describe(_ recipe: BillImportRecipe, table: BillImportTable) -> [BillImportRecipeLine] {
        BillImportRecipeDescriber.lines(for: recipe, table: table)
    }
}
