import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 验证语音记账会话契约的编解码与 yado_ai 的 openapi 一致，工具调用能原样回传。
@Suite("语音记账会话契约")
@MainActor
struct VoiceSessionContractTests {
    @Test("tool_calls 响应解码，canFinishLocally 缺失时按 false 处理")
    func decodesToolCallsResponse() throws {
        let json = """
        {"status":"tool_calls","toolCalls":[
          {"id":"c1","name":"create_transaction","input":{"type":"expense","amount":"28","accountId":"A1",
            "categoryId":"dining","date":"2026-10-20","note":null,"inferredFields":["account"]}},
          {"id":"c2","name":"update_transaction","input":{"id":"T1","patch":{"amount":"40","note":null}}},
          {"id":"c3","name":"search_transactions","input":{"filter":{"keyword":"打车"},"limit":10}}
        ],"canFinishLocally":true}
        """
        let response = try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(json.utf8))
        guard case let .toolCalls(calls, canFinishLocally, followUpAsk) = response else {
            Issue.record("应为 tool_calls")
            return
        }
        #expect(canFinishLocally)
        #expect(followUpAsk == nil)
        #expect(calls.map(\.name) == [.createTransaction, .updateTransaction, .searchTransactions])
        guard case let .createTransaction(_, create) = calls[0],
              case let .updateTransaction(_, update) = calls[1]
        else {
            Issue.record("调用类型不符")
            return
        }
        #expect(create.note == nil)
        #expect(create.inferredFields == [.account])
        #expect(update.patch.amount == "40")
        #expect(update.patch.note == .clear)

        let legacy = #"{"status":"tool_calls","toolCalls":[{"id":"c1","name":"delete_transaction","input":{"id":"T1"}}]}"#
        let legacyResponse = try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(legacy.utf8))
        #expect(legacyResponse == .toolCalls([.deleteTransaction(id: "c1", input: VoiceDeleteTransactionInput(id: "T1"))], canFinishLocally: false))
    }

    @Test("tool_calls 响应带追问时解码 followUpAsk，候选项缺失时为空")
    func decodesToolCallsWithFollowUpAsk() throws {
        let json = """
        {"status":"tool_calls","toolCalls":[{"id":"c1","name":"create_transaction","input":{"type":"expense",
          "amount":"28","accountId":"A1","categoryId":"dining","date":"2026-10-20","note":"午饭","inferredFields":[]}}],
         "canFinishLocally":false,"ask":{"question":"打车花了多少钱？"}}
        """
        let response = try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(json.utf8))
        guard case let .toolCalls(calls, canFinishLocally, followUpAsk) = response else {
            Issue.record("应为 tool_calls")
            return
        }
        #expect(calls.count == 1)
        #expect(!canFinishLocally)
        #expect(followUpAsk == VoiceFollowUpAsk(question: "打车花了多少钱？"))
    }

    @Test("ask 与 reply 响应解码")
    func decodesAskAndReply() throws {
        let ask = #"{"status":"ask","question":"打车花了多少钱？","options":[{"id":"T1","label":"10-19 打车 ¥35"}]}"#
        #expect(try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(ask.utf8))
            == .ask(question: "打车花了多少钱？", options: [VoiceAskOption(id: "T1", label: "10-19 打车 ¥35")]))
        let reply = #"{"status":"reply","text":"已记 1 笔"}"#
        #expect(try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(reply.utf8)) == .reply(text: "已记 1 笔"))
        let accountRequired = #"{"status":"account_required","text":"还没有可用的账户"}"#
        #expect(try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(accountRequired.utf8))
            == .accountRequired(text: "还没有可用的账户"))
    }

    @Test("工具调用原样回传：必填的空备注编码为 null，修改备注区分不改与清空")
    func encodesToolCallsForRoundTrip() throws {
        let create = VoiceToolCall.createTransaction(id: "c1", input: VoiceCreateTransactionInput(
            type: .expense, amount: "28", accountId: "A1", categoryId: "dining",
            date: "2026-10-20", note: nil, inferredFields: []
        ))
        let createJSON = try jsonObject(create)
        let createInput = try #require(createJSON["input"] as? [String: Any])
        #expect(createJSON["name"] as? String == "create_transaction")
        #expect(createInput.keys.contains("note"))
        #expect(createInput["note"] is NSNull)

        let clear = VoiceToolCall.updateTransaction(id: "c2", input: VoiceUpdateTransactionInput(
            id: "T1", patch: VoiceTransactionPatch(note: .clear)
        ))
        let clearPatch = try #require((try jsonObject(clear)["input"] as? [String: Any])?["patch"] as? [String: Any])
        #expect(clearPatch["note"] is NSNull)

        let unchanged = VoiceToolCall.updateTransaction(id: "c3", input: VoiceUpdateTransactionInput(
            id: "T1", patch: VoiceTransactionPatch(amount: "40")
        ))
        let unchangedPatch = try #require((try jsonObject(unchanged)["input"] as? [String: Any])?["patch"] as? [String: Any])
        #expect(!unchangedPatch.keys.contains("note"))
        #expect(unchangedPatch["amount"] as? String == "40")

        // 解码后再编码保持一致
        let decoded = try JSONDecoder().decode(VoiceToolCall.self, from: JSONEncoder().encode(clear))
        #expect(decoded == clear)
    }

    @Test("账户工具调用解码，原样回传时可空字段编码为 null")
    func decodesAndEncodesAccountToolCalls() throws {
        let json = """
        {"status":"tool_calls","toolCalls":[
          {"id":"c1","name":"adjust_balance","input":{"accountId":"A1","targetBalance":null,"delta":"-12.5","note":null}},
          {"id":"c2","name":"transfer","input":{"fromAccountId":null,"toAccountId":"A2","amount":"300",
            "date":"2026-10-20","note":"还花呗","isAmountUncertain":false}},
          {"id":"c3","name":"create_account","input":{"type":"debitCard","templateId":"debitCard.cmb","name":null,
            "balance":"0","lastFourDigits":"1234","note":null,"inferredFields":["balance"]}},
          {"id":"c4","name":"update_account","input":{"accountId":"A1",
            "patch":{"name":"零钱","lastFourDigits":null,"isDefault":true}}},
          {"id":"c5","name":"delete_account","input":{"accountId":"A3"}}
        ],"canFinishLocally":true}
        """
        let response = try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(json.utf8))
        guard case let .toolCalls(calls, _, _) = response else {
            Issue.record("应为 tool_calls")
            return
        }
        #expect(calls.map(\.name) == [.adjustBalance, .transfer, .createAccount, .updateAccount, .deleteAccount])
        guard case let .adjustBalance(_, adjust) = calls[0],
              case let .transfer(_, transfer) = calls[1],
              case let .createAccount(_, create) = calls[2],
              case let .updateAccount(_, update) = calls[3]
        else {
            Issue.record("调用类型不符")
            return
        }
        #expect(adjust.targetBalance == nil)
        #expect(adjust.delta == "-12.5")
        #expect(transfer.fromAccountId == nil)
        #expect(transfer.toAccountId == "A2")
        #expect(create.name == nil)
        #expect(create.inferredFields == [.balance])
        #expect(update.patch == VoiceAccountPatch(name: "零钱", lastFourDigits: .clear, setsDefault: true))

        // 原样回传：必填的可空字段编码为 null，修改中不改的字段不出现
        let adjustInput = try #require(try jsonObject(calls[0])["input"] as? [String: Any])
        #expect(adjustInput["targetBalance"] is NSNull)
        #expect(adjustInput["note"] is NSNull)
        let transferInput = try #require(try jsonObject(calls[1])["input"] as? [String: Any])
        #expect(transferInput["fromAccountId"] is NSNull)
        let createInput = try #require(try jsonObject(calls[2])["input"] as? [String: Any])
        #expect(createInput["name"] is NSNull)
        #expect(createInput["templateId"] as? String == "debitCard.cmb")
        let patch = try #require((try jsonObject(calls[3])["input"] as? [String: Any])?["patch"] as? [String: Any])
        #expect(patch["lastFourDigits"] is NSNull)
        #expect(patch["isDefault"] as? Bool == true)
        #expect(!patch.keys.contains("note"))
        #expect(!patch.keys.contains("isActive"))
        for call in calls {
            #expect(try JSONDecoder().decode(VoiceToolCall.self, from: JSONEncoder().encode(call)) == call)
        }
    }

    @Test("账户修改只写要改的字段，不设为默认时不写 isDefault")
    func encodesAccountPatchSparsely() throws {
        let restore = try jsonObject(VoiceAccountPatch(isActive: true))
        #expect(restore.keys.sorted() == ["isActive"])
        let clearNote = try jsonObject(VoiceAccountPatch(note: .clear))
        #expect(clearNote.keys.sorted() == ["note"])
        #expect(clearNote["note"] is NSNull)
    }

    @Test("账户工具的执行结果按契约编码")
    func encodesAccountToolOutputs() throws {
        let adjusted = try jsonObject(VoiceToolOutput.balanceAdjusted(before: "100", after: "87.5"))
        #expect(adjusted["ok"] as? Bool == true)
        #expect(adjusted["balanceBefore"] as? String == "100")
        #expect(adjusted["balanceAfter"] as? String == "87.5")
        #expect(try jsonObject(VoiceToolOutput.failure(.balanceNotZero))["code"] as? String == "balance_not_zero")
        #expect(try jsonObject(VoiceToolOutput.failure(.hasTransactions))["code"] as? String == "has_transactions")
    }

    @Test("免费版上限拦下新建时按契约编码为 membership_required")
    func encodesMembershipRequired() throws {
        let output = try jsonObject(VoiceToolOutput.failure(.membershipRequired))
        #expect(output["ok"] as? Bool == false)
        #expect(output["code"] as? String == "membership_required")
    }

    @Test("请求与事件按契约编码")
    func encodesRequestAndEvents() throws {
        let request = VoiceSessionTurnRequest(
            locale: "zh-Hans",
            capabilities: [.accountTools],
            now: "2026-10-20T12:30:00-07:00",
            defaultAccountId: nil,
            accounts: [
                VoiceAccountOption(
                    id: "A1", name: "微信", isActive: true, type: "virtualAccount", balance: "12.5",
                    lastUsedDate: "2026-10-19"
                ),
                VoiceAccountOption(id: "A2", name: "花呗", isActive: true, type: "creditCard", balance: "-800"),
                VoiceAccountOption(
                    id: "A3", name: "公积金", isActive: true, type: "customAsset", balance: "30000",
                    excludedFromNetWorth: true
                ),
            ],
            categories: [VoiceCategoryOption(id: "other", name: "其他", type: .expense)],
            events: [
                .user(text: "午饭 28", selectedOptionId: nil),
                .toolCall(.deleteTransaction(id: "c1", input: VoiceDeleteTransactionInput(id: "T1"))),
                .toolResult(VoiceToolResult(toolCallId: "c1", name: .deleteTransaction, output: .failure(.notFound))),
                .toolResult(VoiceToolResult(toolCallId: "c2", name: .createTransaction, output: .created(id: "T2"))),
                .assistant(text: "已记 1 笔"),
            ],
            currency: "CNY"
        )
        let object = try jsonObject(request)
        #expect(object["defaultAccountId"] is NSNull)
        #expect(object["currency"] as? String == "CNY")
        #expect(object["capabilities"] as? [String] == ["account_tools"])
        let accounts = try #require(object["accounts"] as? [[String: Any]])
        #expect(accounts.map { $0["type"] as? String } == ["virtualAccount", "creditCard", "customAsset"])
        #expect(accounts.map { $0["balance"] as? String } == ["12.5", "-800", "30000"])
        // 没记过收支的账户不带最近记账日期
        #expect(accounts[0]["lastUsedDate"] as? String == "2026-10-19")
        #expect(!accounts[1].keys.contains("lastUsedDate"))
        // 只有关掉「计入净资产」的账户带这个键，计入的不发送
        #expect(!accounts[0].keys.contains("excludedFromNetWorth"))
        #expect(!accounts[1].keys.contains("excludedFromNetWorth"))
        #expect(accounts[2]["excludedFromNetWorth"] as? Bool == true)
        let events = try #require(object["events"] as? [[String: Any]])
        #expect(events.map { $0["kind"] as? String } == ["user", "tool_call", "tool_result", "tool_result", "assistant"])
        #expect(!events[0].keys.contains("selectedOptionId"))
        let failure = try #require((events[2]["toolResult"] as? [String: Any])?["output"] as? [String: Any])
        #expect(failure["ok"] as? Bool == false)
        #expect(failure["code"] as? String == "not_found")
        let created = try #require((events[3]["toolResult"] as? [String: Any])?["output"] as? [String: Any])
        #expect(created["ok"] as? Bool == true)
        #expect(created["id"] as? String == "T2")
    }

    @Test("请求总是带账本币种，值就是传入的币种")
    func requestAlwaysEncodesLedgerCurrency() throws {
        for code in ["CNY", "USD", "JPY"] {
            let request = VoiceSessionTurnRequest(
                locale: "en",
                capabilities: [],
                now: "2026-10-20T12:30:00-07:00",
                defaultAccountId: nil,
                accounts: [],
                categories: [],
                events: [.user(text: "lunch 35 dollars", selectedOptionId: nil)],
                currency: code
            )
            let object = try jsonObject(request)
            #expect(object["currency"] as? String == code)
        }
    }

    @Test("请求带新建账户能选的机构，没有时不编码")
    func requestEncodesAccountTemplatesOnlyWhenPresent() throws {
        var request = VoiceSessionTurnRequest(
            locale: "en",
            capabilities: [.accountTools],
            now: "2026-10-20T12:30:00-07:00",
            defaultAccountId: nil,
            accounts: [],
            categories: [],
            events: [.user(text: "add a Chase card", selectedOptionId: nil)],
            currency: "USD"
        )
        #expect(try jsonObject(request)["accountTemplates"] == nil)

        request.accountTemplates = [
            VoiceAccountTemplateOption(id: "debitCard.chase", name: "Chase"),
            VoiceAccountTemplateOption(id: "debitCard.other", name: "Other Bank"),
        ]
        let templates = try #require(try jsonObject(request)["accountTemplates"] as? [[String: Any]])
        #expect(templates.count == 2)
        #expect(templates[0]["id"] as? String == "debitCard.chase")
        #expect(templates[0]["name"] as? String == "Chase")
        #expect(templates[1]["id"] as? String == "debitCard.other")
    }

    @Test("请求带「记住的习惯」，没有时不编码，没定过的那一项不带")
    func requestEncodesNoteHabitsOnlyWhenPresent() throws {
        var request = VoiceSessionTurnRequest(
            locale: "zh-Hans",
            capabilities: [],
            now: "2026-12-23T12:30:00+08:00",
            defaultAccountId: nil,
            accounts: [],
            categories: [],
            events: [.user(text: "瑞幸 15", selectedOptionId: nil)],
            currency: "CNY"
        )
        #expect(try jsonObject(request)["noteHabits"] == nil)
        #expect(try jsonObject(request)["paymentHabits"] == nil)

        request.noteHabits = [
            VoiceNoteHabit(note: "瑞幸", type: .expense, categoryId: "dining"),
            VoiceNoteHabit(note: "加油", type: .expense, categoryId: "automotive", accountId: "A1"),
        ]
        let habits = try #require(try jsonObject(request)["noteHabits"] as? [[String: Any]])
        #expect(habits.count == 2)
        #expect(habits[0]["note"] as? String == "瑞幸")
        #expect(habits[0]["type"] as? String == "expense")
        #expect(habits[0]["categoryId"] as? String == "dining")
        #expect(!habits[0].keys.contains("accountId"))
        #expect(habits[1]["accountId"] as? String == "A1")

        request.noteHabits = [VoiceNoteHabit(note: "山姆", type: .expense, accountId: "A1")]
        request.paymentHabits = [VoicePaymentHabit(method: "招商银行(9999)", accountId: "A1")]
        let accountOnly = try #require(try jsonObject(request)["noteHabits"] as? [[String: Any]])
        #expect(!accountOnly[0].keys.contains("categoryId"))
        let payments = try #require(try jsonObject(request)["paymentHabits"] as? [[String: Any]])
        #expect(payments[0]["method"] as? String == "招商银行(9999)")
        #expect(payments[0]["accountId"] as? String == "A1")
    }

    @Test("请求带输入来源，没有时不编码；没指定时按图片和识别耗时推断")
    func requestEncodesInputSourceOnlyWhenPresent() throws {
        var request = VoiceSessionTurnRequest(
            locale: "zh-Hans",
            capabilities: [],
            now: "2026-10-20T12:30:00-07:00",
            defaultAccountId: nil,
            accounts: [],
            categories: [],
            events: [.user(text: "午饭 28", selectedOptionId: nil)],
            currency: "CNY"
        )
        #expect(try jsonObject(request)["source"] == nil)
        request.source = .screenshot
        #expect(try jsonObject(request)["source"] as? String == "screenshot")

        let image = VoiceImageUpload(fileName: "a.jpg", data: Data([0xFF]))
        #expect(VoiceSession.inputSource(images: [image], speechFinalizeDuration: .milliseconds(300)) == .image)
        #expect(VoiceSession.inputSource(images: [], speechFinalizeDuration: .milliseconds(300)) == .voice)
        #expect(VoiceSession.inputSource(images: [], speechFinalizeDuration: nil) == .text)
    }

    @Test("卡号后四位只发 1 到 4 位 ASCII 数字")
    func cardDigitsOnlyASCII() {
        #expect(VoiceSessionContext.cardDigits("1234") == "1234")
        #expect(VoiceSessionContext.cardDigits("56") == "56")
        #expect(VoiceSessionContext.cardDigits(nil) == nil)
        #expect(VoiceSessionContext.cardDigits("") == nil)
        #expect(VoiceSessionContext.cardDigits("12345") == nil)
        #expect(VoiceSessionContext.cardDigits("１２３４") == nil)
    }

    @Test("会话上下文带账本币种，币种不同的账户不能记账")
    func sessionContextCarriesLedgerCurrency() throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let earliest = makeAccount(name: "美元账户", currency: "USD", createdAt: 1_000)
        let later = makeAccount(name: "人民币账户", currency: "CNY", createdAt: 2_000)
        context.insert(earliest)
        context.insert(later)
        try context.save()

        let sessionContext = VoiceSessionContext.make(container: container, locale: Locale(identifier: "zh-Hans"))

        // 账本币种取最早建的账户：USD；人民币账户和账本币种不一致，不能记账
        #expect(sessionContext.currencyCode == "USD")
        let options = Dictionary(uniqueKeysWithValues: sessionContext.accounts.map { ($0.id, $0.isActive) })
        #expect(options[earliest.id.uuidString] == true)
        #expect(options[later.id.uuidString] == false)
    }

    @Test("带图片的一句话编码为 user 事件和 images")
    func encodesUserEventWithImages() throws {
        let request = VoiceSessionTurnRequest(
            locale: "zh-Hans",
            capabilities: [],
            now: "2026-10-20T12:30:00-07:00",
            defaultAccountId: nil,
            accounts: [],
            categories: [],
            events: [.userWithImages(text: "记一下", images: [VoiceSessionImage(data: "AAEC", mediaType: "image/jpeg")])],
            currency: "CNY"
        )
        let object = try jsonObject(request)
        let event = try #require((object["events"] as? [[String: Any]])?.first)
        #expect(event["kind"] as? String == "user")
        #expect(event["text"] as? String == "记一下")
        let image = try #require((event["images"] as? [[String: Any]])?.first)
        #expect(image["data"] as? String == "AAEC")
        #expect(image["mediaType"] as? String == "image/jpeg")
        // 聊天页发的图片不带 screenshot，服务端照旧用 text
        #expect(event["screenshot"] == nil)
    }

    @Test("截图记账的事件带 screenshot：写了补充带 note，没写时是空对象")
    func encodesScreenshotNote() throws {
        func screenshot(note: String) throws -> [String: Any] {
            let event = VoiceSessionEvent.userWithImages(
                text: "默认说明",
                images: [VoiceSessionImage(data: "AAEC", mediaType: "image/jpeg")],
                screenshot: VoiceScreenshotRequest(note: note)
            )
            let object = try jsonObject(event)
            return try #require(object["screenshot"] as? [String: Any])
        }
        let written = try screenshot(note: "便利店都算餐饮")
        #expect(written["note"] as? String == "便利店都算餐饮")
        let empty = try screenshot(note: "")
        #expect(empty.isEmpty)
    }

    @Test("查询结果中没有备注的流水编码为 null")
    func encodesSearchItemWithNullNote() throws {
        let output = VoiceToolOutput.searchResult(total: 1, items: [VoiceTransactionItem(
            id: "T1", date: "2026-10-20", type: .income, amount: "100", categoryId: "salary",
            accountId: "A1", note: nil, isEditable: false
        )])
        let object = try jsonObject(output)
        let item = try #require((object["items"] as? [[String: Any]])?.first)
        #expect(item["note"] is NSNull)
        #expect(item["isEditable"] as? Bool == false)
        #expect(item["recurringRuleId"] is NSNull)
        #expect(object["total"] as? Int == 1)
        #expect(object["isApproximate"] == nil)
    }

    @Test("近似查询结果带 isApproximate，总数就是返回的笔数")
    func encodesApproximateSearchResult() throws {
        let output = VoiceToolOutput.approximateSearchResult(items: [
            VoiceTransactionItem(
                id: "T1", date: "2026-10-20", type: .expense, amount: "28", categoryId: "food",
                accountId: "A1", note: "瑞幸", isEditable: true
            ),
            VoiceTransactionItem(
                id: "T2", date: "2026-10-18", type: .expense, amount: "30", categoryId: "food",
                accountId: "A1", note: nil, isEditable: true
            ),
        ])
        let object = try jsonObject(output)
        #expect(object["ok"] as? Bool == true)
        #expect(object["isApproximate"] as? Bool == true)
        #expect(object["total"] as? Int == 2)
        let ids = (object["items"] as? [[String: Any]])?.map { $0["id"] as? String }
        let expectedIDs: [String?] = ["T1", "T2"]
        #expect(ids == expectedIDs)
    }

    @Test("周期记账自动记入的流水在查询结果里带规则 id")
    func encodesSearchItemWithRecurringRule() throws {
        let item = try jsonObject(VoiceTransactionItem(
            id: "T1", date: "2026-10-20", type: .expense, amount: "3000", categoryId: "housing",
            accountId: "A1", note: "房租", isEditable: true, recurringRuleId: "R1"
        ))
        #expect(item["recurringRuleId"] as? String == "R1")
    }

    @Test("周期记账工具调用解码，原样回传时可空字段编码为 null")
    func decodesAndEncodesRecurringToolCalls() throws {
        let json = """
        {"status":"tool_calls","toolCalls":[
          {"id":"c1","name":"search_recurring_rules","input":{"filter":{"statuses":["active","paused"],"keyword":"房租"},"limit":5}},
          {"id":"c2","name":"create_recurring_rule","input":{"type":"expense","amount":"3000","accountId":"A1",
            "categoryId":"housing","note":null,"frequency":"monthly","nextDueDate":"2026-11-01","endDate":null,
            "inferredFields":["account"]}},
          {"id":"c3","name":"update_recurring_rule","input":{"ruleId":"R1",
            "patch":{"amount":"3200","endDate":null,"isPaused":false}}},
          {"id":"c4","name":"delete_recurring_rule","input":{"ruleId":"R2"}}
        ],"canFinishLocally":true}
        """
        let response = try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(json.utf8))
        guard case let .toolCalls(calls, _, _) = response else {
            Issue.record("应为 tool_calls")
            return
        }
        #expect(calls.map(\.name) == [.searchRecurringRules, .createRecurringRule, .updateRecurringRule, .deleteRecurringRule])
        guard case let .searchRecurringRules(_, search) = calls[0],
              case let .createRecurringRule(_, create) = calls[1],
              case let .updateRecurringRule(_, update) = calls[2],
              case let .deleteRecurringRule(_, delete) = calls[3]
        else {
            Issue.record("调用类型不符")
            return
        }
        #expect(search.filter == VoiceRecurringRuleFilter(statuses: [.active, .paused], keyword: "房租"))
        #expect(search.limit == 5)
        #expect(create.frequency == .monthly)
        #expect(create.note == nil)
        #expect(create.endDate == nil)
        #expect(create.inferredFields == [.account])
        // endDate 为 null 表示改为一直重复，不出现表示不改
        #expect(update.patch == VoiceRecurringRulePatch(amount: "3200", endDate: .clear, isPaused: false))
        #expect(delete.ruleId == "R2")

        let createInput = try #require(try jsonObject(calls[1])["input"] as? [String: Any])
        #expect(createInput["note"] is NSNull)
        #expect(createInput["endDate"] is NSNull)
        let patch = try #require((try jsonObject(calls[2])["input"] as? [String: Any])?["patch"] as? [String: Any])
        #expect(patch.keys.sorted() == ["amount", "endDate", "isPaused"])
        #expect(patch["endDate"] is NSNull)
        let filter = try #require((try jsonObject(calls[0])["input"] as? [String: Any])?["filter"] as? [String: Any])
        #expect(filter.keys.sorted() == ["keyword", "statuses"])
        for call in calls {
            #expect(try JSONDecoder().decode(VoiceToolCall.self, from: JSONEncoder().encode(call)) == call)
        }
    }

    @Test("周期记账修改只写要改的字段")
    func encodesRecurringPatchSparsely() throws {
        let pause = try jsonObject(VoiceRecurringRulePatch(isPaused: true))
        #expect(pause.keys.sorted() == ["isPaused"])
        let schedule = try jsonObject(VoiceRecurringRulePatch(frequency: .weekly, nextDueDate: "2026-11-02", endDate: .set("2027-11-02")))
        #expect(schedule.keys.sorted() == ["endDate", "frequency", "nextDueDate"])
        #expect(schedule["frequency"] as? String == "weekly")
        #expect(schedule["endDate"] as? String == "2027-11-02")
    }

    @Test("周期记账工具的执行结果按契约编码")
    func encodesRecurringToolOutputs() throws {
        let saved = try jsonObject(VoiceToolOutput.recurringRuleSaved(
            id: "R1", status: .active, nextDueDate: "2026-12-01", recordedTransactionIds: ["T1"]
        ))
        #expect(saved["ok"] as? Bool == true)
        #expect(saved["id"] as? String == "R1")
        #expect(saved["status"] as? String == "active")
        #expect(saved["nextDueDate"] as? String == "2026-12-01")
        #expect(saved["recordedTransactionIds"] as? [String] == ["T1"])

        let search = try jsonObject(VoiceToolOutput.recurringRuleSearchResult(total: 3, items: [VoiceRecurringRuleItem(
            id: "R1", type: .expense, amount: "3000", categoryId: "housing", accountId: "A1", note: nil,
            frequency: .monthly, nextDueDate: "2026-12-01", endDate: nil, status: .unavailable
        )]))
        #expect(search["total"] as? Int == 3)
        let item = try #require((search["items"] as? [[String: Any]])?.first)
        #expect(item["note"] is NSNull)
        #expect(item["endDate"] is NSNull)
        #expect(item["frequency"] as? String == "monthly")
        #expect(item["status"] as? String == "unavailable")
    }

    @Test("订阅工具调用解码：修改里不出现表示不改、null 表示清空或关闭，原样回传时保持一致")
    func decodesAndEncodesSubscriptionToolCalls() throws {
        let json = """
        {"status":"tool_calls","canFinishLocally":true,"toolCalls":[
          {"id":"c1","name":"create_subscription","input":{"name":"Netflix","amount":"68","frequency":"monthly",
            "category":"media","channel":"appStore","status":"active","nextChargeDate":"2026-10-28",
            "reminderDaysBefore":null,"note":null,"bookkeeping":{"accountId":"A1","categoryId":null},
            "inferredFields":["chargeDate"]}},
          {"id":"c2","name":"update_subscription","input":{"subscriptionId":"S1","patch":{
            "status":"cancelled","reminderDaysBefore":null,"bookkeeping":null,"keepsRecurringRule":true}}},
          {"id":"c3","name":"delete_subscription","input":{"subscriptionId":"S2","keepsRecurringRule":false}}
        ]}
        """
        let response = try JSONDecoder().decode(VoiceSessionTurnResponse.self, from: Data(json.utf8))
        guard case let .toolCalls(calls, _, _) = response, calls.count == 3 else {
            Issue.record("应为三个工具调用")
            return
        }
        guard case let .createSubscription(_, create) = calls[0] else {
            Issue.record("第一个应为新建订阅")
            return
        }
        #expect(create.bookkeeping == VoiceSubscriptionBookkeeping(accountId: "A1", categoryId: nil))
        #expect(create.inferredFields == [.chargeDate])
        guard case let .updateSubscription(_, update) = calls[1] else {
            Issue.record("第二个应为修改订阅")
            return
        }
        #expect(update.patch.status == .cancelled)
        #expect(update.patch.reminderDaysBefore == .clear)
        #expect(update.patch.bookkeeping == .clear)
        #expect(update.patch.note == nil)
        #expect(update.patch.keepsRecurringRule == true)

        let createObject = try #require(try jsonObject(calls[0])["input"] as? [String: Any])
        #expect(createObject["reminderDaysBefore"] is NSNull)
        #expect((createObject["bookkeeping"] as? [String: Any])?["categoryId"] is NSNull)
        let patchObject = try #require((try jsonObject(calls[1])["input"] as? [String: Any])?["patch"] as? [String: Any])
        #expect(patchObject["bookkeeping"] is NSNull)
        #expect(!patchObject.keys.contains("note"))
        for call in calls {
            #expect(try JSONDecoder().decode(VoiceToolCall.self, from: JSONEncoder().encode(call)) == call)
        }
    }

    @Test("当前版本声明账户工具、周期记账工具、订阅工具、外币、外币账户、订阅的更多周期、近似查询和建议新分类")
    func declaresCapabilities() throws {
        let request = VoiceSessionTurnRequest(
            locale: "zh-Hans", capabilities: VoiceSessionCapability.declared, now: "2026-10-20T12:30:00+08:00",
            defaultAccountId: nil, accounts: [], categories: [], events: [], currency: "CNY"
        )
        #expect(
            try jsonObject(request)["capabilities"] as? [String]
                == [
                    "account_tools", "recurring_tools", "subscription_tools", "foreign_currency", "foreign_accounts",
                    "subscription_cycles", "approximate_search", "category_suggestions",
                ]
        )
    }

    @Test("获取凭证失败时也记下凭证耗时，且没有发出请求")
    func recordsTokenTimingWhenTokenFails() async throws {
        let cases: [(ServiceAuthError, VoiceSessionAPIError)] = [
            (.unavailable, .network),
            (.sessionExpired, .sessionExpired),
            (.notSignedIn, .notSignedIn),
        ]
        let endpoint = try #require(URL(string: "https://example.invalid"))
        let request = VoiceSessionTurnRequest(
            locale: "zh-Hans", capabilities: [], now: "2026-10-20T12:30:00-07:00", defaultAccountId: nil,
            accounts: [], categories: [], events: [.user(text: "午饭 28", selectedOptionId: nil)], currency: "CNY"
        )
        for (authError, expected) in cases {
            // 模拟凭证过期后刷新很慢、最终失败
            let api = VoiceSessionAPI(endpoint: endpoint) {
                try await Task.sleep(for: .milliseconds(20))
                throw authError
            }
            let trace = VoiceRequestTrace(sessionID: "S", turn: 1, request: 1)
            await #expect(throws: expected) {
                try await api.send(request, turnID: UUID(), tier: nil, trace: trace)
            }
            #expect((trace.tokenMs ?? 0) >= 20)
            #expect(trace.transportMs == nil)
            #expect(trace.statusCode == nil)
        }
    }

    @Test("请求带上 App 版本请求头，和 AppVersion.current 一致")
    func requestCarriesAppVersionHeader() throws {
        let endpoint = try #require(URL(string: "https://example.invalid"))
        let request = VoiceSessionTurnRequest(
            locale: "zh-Hans", capabilities: [], now: "2026-10-20T12:30:00-07:00", defaultAccountId: nil,
            accounts: [], categories: [], events: [.user(text: "午饭 28", selectedOptionId: nil)], currency: "CNY"
        )
        let trace = VoiceRequestTrace(sessionID: "S", turn: 1, request: 1)
        let api = VoiceSessionAPI(endpoint: endpoint) { "token" }
        let urlRequest = try api.makeURLRequest(request, turnID: UUID(), tier: nil, trace: trace, token: "abc")
        #expect(urlRequest.value(forHTTPHeaderField: AppVersion.headerName) == AppVersion.current)
    }

    @Test("AI 暂停时的回复按失败处理；普通回复、别的 reason 照常解码，不符合契约的按契约错误")
    func decodesAIPausedReplyAsFailure() throws {
        let paused = Data(#"{"status":"reply","text":"AI 正在升级中，请稍后再试。","reason":"ai_paused"}"#.utf8)
        #expect(throws: VoiceSessionAPIError.aiPaused) {
            try VoiceSessionAPI.decodeResponse(paused)
        }
        let reply = Data(#"{"status":"reply","text":"已记 1 笔"}"#.utf8)
        #expect(try VoiceSessionAPI.decodeResponse(reply) == .reply(text: "已记 1 笔"))
        let otherReason = Data(#"{"status":"reply","text":"已记 1 笔","reason":"something_new"}"#.utf8)
        #expect(try VoiceSessionAPI.decodeResponse(otherReason) == .reply(text: "已记 1 笔"))
        // 只有 reply 才认这个 reason
        let ask = Data(#"{"status":"ask","question":"打车花了多少钱？","options":[],"reason":"ai_paused"}"#.utf8)
        #expect(try VoiceSessionAPI.decodeResponse(ask) == .ask(question: "打车花了多少钱？", options: []))
        #expect(throws: VoiceSessionAPIError.invalidContract) {
            try VoiceSessionAPI.decodeResponse(Data("not json".utf8))
        }
    }

    @Test("错误状态码映射：429 区分每分钟与每天，402 点数不足，409 轮次失效，503 区分全站总量用完和 AI 暂停")
    func mapsErrorStatusCodes() {
        let daily = Data(#"{"code":"TOO_MANY_REQUESTS","message":"x","details":{"rule":"per_day"}}"#.utf8)
        let minute = Data(#"{"code":"TOO_MANY_REQUESTS","message":"x","details":{"rule":"per_minute"}}"#.utf8)
        let concurrent = Data(#"{"code":"TOO_MANY_REQUESTS","message":"x","details":{"rule":"concurrent"}}"#.utf8)
        let capacityExhausted = Data(#"{"code":"AI_CAPACITY_EXHAUSTED","message":"x"}"#.utf8)
        let notConfigured = Data(#"{"code":"AI_NOT_CONFIGURED","message":"x"}"#.utf8)
        let aiPaused = Data(#"{"code":"AI_PAUSED","message":"x"}"#.utf8)
        #expect(VoiceSessionAPI.error(statusCode: 429, body: daily) == .rateLimited(isDaily: true))
        #expect(VoiceSessionAPI.error(statusCode: 429, body: minute) == .rateLimited(isDaily: false))
        // 并发超限沿用普通限流的映射，只有 per_day 才当作每日用完
        #expect(VoiceSessionAPI.error(statusCode: 429, body: concurrent) == .rateLimited(isDaily: false))
        #expect(VoiceSessionAPI.error(statusCode: 413, body: Data()) == .sessionTooLong)
        #expect(VoiceSessionAPI.error(statusCode: 503, body: capacityExhausted) == .capacityExhausted)
        #expect(VoiceSessionAPI.error(statusCode: 503, body: aiPaused) == .aiPaused)
        #expect(VoiceSessionAPI.error(statusCode: 502, body: aiPaused) == .serviceUnavailable)
        #expect(VoiceSessionAPI.error(statusCode: 503, body: notConfigured) == .serviceUnavailable)
        #expect(VoiceSessionAPI.error(statusCode: 503, body: Data()) == .serviceUnavailable)
        #expect(VoiceSessionAPI.error(statusCode: 502, body: Data()) == .serviceUnavailable)
        // 只有 503 才认全站总量用完的错误码
        #expect(VoiceSessionAPI.error(statusCode: 502, body: capacityExhausted) == .serviceUnavailable)
        #expect(VoiceSessionAPI.error(statusCode: 401, body: Data()) == .unauthorized)
        #expect(VoiceSessionAPI.error(statusCode: 402, body: Data()) == .insufficientPoints)
        // 不是会员用了会员专属的模型；别的 403 仍按契约错误
        let membershipRequired = Data(#"{"code":"MEMBERSHIP_REQUIRED","message":"x"}"#.utf8)
        #expect(VoiceSessionAPI.error(statusCode: 403, body: membershipRequired) == .membershipRequired)
        #expect(VoiceSessionAPI.error(statusCode: 403, body: Data()) == .invalidContract)
        #expect(VoiceSessionAPI.error(statusCode: 409, body: Data()) == .turnInvalid)
        #expect(VoiceSessionAPI.error(statusCode: 426, body: Data()) == .upgradeRequired)
        #expect(VoiceSessionAPI.error(statusCode: 400, body: Data()) == .invalidContract)
    }

    @Test("账户余额按带符号、最多两位小数的十进制字符串发送")
    func formatsAccountBalance() {
        #expect(VoiceSessionContext.balanceString(Decimal(string: "3000")!) == "3000")
        #expect(VoiceSessionContext.balanceString(Decimal(string: "-12.5")!) == "-12.5")
        #expect(VoiceSessionContext.balanceString(Decimal(string: "0.125")!) == "0.13")
        #expect(VoiceSessionContext.balanceString(.zero) == "0")
    }

    @Test("上下文的语言与时刻格式")
    func formatsLocaleAndTimestamp() throws {
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "zh-Hans")) == "zh-Hans")
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "zh")) == "zh-Hans")
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "zh-Hans-HK")) == "zh-Hans")
        // 繁体中文界面（写明繁体，或没写文字但地区默认繁体）在服务端支持 zh-Hant 之前也发 zh-Hans
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "zh-Hant")) == "zh-Hans")
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "zh_TW")) == "zh-Hans")
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "zh-HK")) == "zh-Hans")
        #expect(VoiceSessionContext.localeCode(for: Locale(identifier: "en_US")) == "en")
        let timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let date = Date(timeIntervalSince1970: 1_792_470_600) // 2026-10-20T04:30:00Z
        #expect(VoiceSessionContext.timestamp(date, timeZone: timeZone) == "2026-10-20T12:30:00+08:00")
    }

    @Test("Logto token 接口返回 invalid_grant 或 invalid_target 时判定凭证失效")
    func detectsRevokedCredentials() {
        #expect(AuthStore.isRevokedTokenResponse(statusCode: 400, body: Data(#"{"error":"invalid_grant"}"#.utf8)))
        #expect(AuthStore.isRevokedTokenResponse(statusCode: 400, body: Data(#"{"code":"oidc.invalid_target"}"#.utf8)))
        #expect(!AuthStore.isRevokedTokenResponse(statusCode: 400, body: Data(#"{"error":"invalid_request"}"#.utf8)))
        #expect(!AuthStore.isRevokedTokenResponse(statusCode: 500, body: Data(#"{"error":"invalid_grant"}"#.utf8)))
        #expect(!AuthStore.isRevokedTokenResponse(statusCode: 400, body: nil))
    }

    /// 只带币种和创建时间的现金账户。
    private func makeAccount(name: String, currency: String, createdAt: TimeInterval) -> Account {
        Account(
            id: UUID(),
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: name,
            note: nil,
            lastFourDigits: nil,
            balance: 0,
            currencyCode: currency,
            createdAt: Date(timeIntervalSince1970: createdAt),
            updatedAt: Date(timeIntervalSince1970: createdAt)
        )
    }

    /// 编码为 JSON 对象，便于检查字段是否出现、是否为 null。
    private func jsonObject(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
