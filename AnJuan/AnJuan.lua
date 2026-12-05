-- 案卷 AnJuan
-- 在任务日志中借用 Dialogue UI（DialogueUI，Raenore/Peterodox）的任务详情大界面阅读任务。
--
-- 原理（务必理解后再改动）：
--   Dialogue UI 渲染任务详情时，标题/正文/目标/奖励全部从暴雪的"任务报价（offer）"接口现取：
--   GetQuestID / GetTitleText / GetQuestText / GetObjectiveText / GetNumQuestRewards / ...
--   而这些全局名在它自己的 Lua 文件加载时就被 `local GetX = GetX` 固化成了文件局部变量，
--   运行时替换全局是无效的。因此本插件必须先于 Dialogue UI 加载
--   （依靠文件夹字母序 AnJuan < DialogueUI，TOC 里不能有任何依赖声明），
--   在全局名上装一层代理：平时原样透传（零影响）；"阅读"期间返回任务日志的数据。
--   阅读 UI 关闭后自动恢复透传，NPC 对话流程不受任何影响。
--
-- 没装 / 没启用 Dialogue UI 时本插件不启动任何功能（只留一句提示）。
--
-- 已知限制（相对 NPC 接任务时的差异）：
--   - 底部"已接受任务"灰色按钮会被隐藏（任务已在日志中，无意义）；
--   - 空格确认键在该界面无效（它的确认键指向隐藏的按钮），用 OK / ESC / 右键关闭；
--   - 头像固定隐藏（日志接口给不了接任务时的 NPC 立绘数据）；
--   - 经验/金钱两行小图标悬停不出提示（Dialogue UI 原生即如此）。

local ADDON_NAME = "AnJuan";

local GetTime = GetTime;
local C_QuestLog = C_QuestLog;
local C_QuestInfoSystem = C_QuestInfoSystem;
local AnJuanDB;   -- SavedVariables：{ trackerIcon = 序号 }

------------------------------------------------------------------------
-- 加载顺序自检：Dialogue UI 若已先加载，代理将无法被它捕获，功能整体失效
------------------------------------------------------------------------

local loadOrderOK = true;
if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("DialogueUI") then
	loadOrderOK = false;
end

------------------------------------------------------------------------
-- 阅读会话状态与代理
------------------------------------------------------------------------

local session = {
	active = false,      -- 正在阅读（从点击"阅读"起，到 DUIQuestFrame 隐藏止）
	qid = nil,           -- 正在阅读的任务 ID
	windowUntil = 0,     -- "取数窗口"截止时间：只有窗口内才返回日志数据
	skipGuard = nil,     -- 让下一次 GetQuestID 返回 0（绕过它渲染入口的自动接取守卫）
};

local orig = {};         -- 被代理的全局原函数

local function InWindow()
	return session.active and GetTime() < session.windowUntil;
end

local function OpenWindow(duration)
	-- 窗口要盖住渲染本身 + 它的延迟刷新（QUEST_ITEM_UPDATE 后 0.5s 重渲染）
	session.windowUntil = GetTime() + (duration or 0.8);
end

local function Proxy(name, impl)
	orig[name] = _G[name];
	_G[name] = function(...)
		if session.active then
			return impl(...)
		end
		return orig[name](...);
	end;
end

if loadOrderOK then
	-- 透传以外的值统一返回"空"，避免读到上一次 NPC 对话残留的报价数据

	Proxy("GetQuestID", function()
		-- 窗口外必须返回 0 而不是日志 qid：它的 FlagQuestDeclined 在按钮点击时
		-- 会读 GetQuestID，返回真 qid 会污染它"区域触发任务拒接计数"
		if session.skipGuard then
			-- 让它 HandleQuestDetail 顶部的自动接取守卫查不到任务（只跳过这一次调用）
			session.skipGuard = nil;
			return 0;
		end
		return InWindow() and session.qid or 0;
	end);

	Proxy("GetTitleText", function()
		return C_QuestLog.GetTitleForQuestID(session.qid) or "";
	end);

	Proxy("GetQuestText", function()
		-- 返回值：描述, 目标概述（与报价接口 GetQuestText 同形）
		return GetQuestLogQuestText();
	end);

	Proxy("GetObjectiveText", function()
		return select(2, GetQuestLogQuestText());
	end);

	Proxy("GetSuggestedGroupSize", function()
		local n = C_QuestLog.GetSuggestedGroupSize and C_QuestLog.GetSuggestedGroupSize(session.qid);
		return n or 0;
	end);

	Proxy("GetQuestPortraitGiver", function()
		return 0;   -- 日志任务没有立绘数据，直接不显示
	end);

	Proxy("IsCurrentQuestFailed", function()
		return false;
	end);

	Proxy("QuestGetAutoAccept", function()
		return false;
	end);

	-- ---- 奖励区（Dialogue UI 的 QuestRewards.lua / UITemplates.lua 在加载时捕获这些全局）----
	-- 注意：这些代理在"整个阅读会话"内生效（含悬停提示期），不能用取数窗口门禁——
	-- 悬停发生在渲染窗口关闭之后，门禁会导致提示读到空数据（v0.1.6 的教训）。

	Proxy("GetNumQuestRewards", function()
		return GetNumQuestLogRewards(session.qid) or 0;
	end);

	Proxy("GetNumQuestChoices", function()
		return GetNumQuestLogChoices(session.qid) or 0;
	end);

	Proxy("GetRewardMoney", function()
		return GetQuestLogRewardMoney(session.qid) or 0;
	end);

	Proxy("GetRewardXP", function()
		return GetQuestLogRewardXP(session.qid) or 0;
	end);

	Proxy("GetRewardHonor", function()
		if GetQuestLogRewardHonor then
			local honor = GetQuestLogRewardHonor(session.qid);
			if type(honor) == "number" then
				return honor;
			end
		end
		return 0;
	end);

	Proxy("GetRewardTitle", function()
		return nil;   -- 日志接口取称号奖励不可靠，先不显示
	end);

	Proxy("GetRewardSkillPoints", function()
		return false;
	end);

	Proxy("GetRewardArtifactXP", function()
		return 0;
	end);

	Proxy("GetQuestItemInfo", function(questInfoType, index)
		-- 报价接口返回 name, texture, count, quality, isUsable[,...]
		-- 日志接口同形（多出的返回值无害）
		-- 悬停提示也走这里（GameTooltip:SetQuestItem 直读该全局），必须整个会话有效
		if questInfoType == "choice" then
			return GetQuestLogChoiceInfo(index, session.qid);
		end
		return GetQuestLogRewardInfo(index, session.qid);
	end);

	Proxy("GetQuestItemLink", function(questInfoType, index)
		-- 实测该接口在这套客户端不接受 questID 三参形式（返回 nil），
		-- 退回用日志奖励信息里的 itemID 构建真正的游戏链接（裸 "item:id" 无法解析）
		local ok, link = pcall(orig.GetQuestItemLink, questInfoType, index, session.qid);
		if ok and link and link ~= "" then
			return link;
		end
		local itemID, name, quality = AnJuan_ResolveLogItemID and AnJuan_ResolveLogItemID(questInfoType, index);
		if itemID then
			return AnJuan_BuildItemLink(itemID, name, quality);
		end
		return nil;
	end);

	Proxy("GetQuestItemInfoLootType", function()
		return 0;   -- 0 = 物品；日志侧的货币型选择奖励极少见，先按物品处理
	end);

	Proxy("GetNumRewardCurrencies", function()
		if C_QuestInfoSystem and C_QuestInfoSystem.GetQuestRewardCurrencies then
			local list = C_QuestInfoSystem.GetQuestRewardCurrencies(session.qid);
			return list and #list or 0;
		end
		return 0;
	end);

	-- C_QuestOffer 的声望奖励读报价状态，阅读期间返回空
	if C_QuestOffer and C_QuestOffer.GetQuestOfferMajorFactionReputationRewards then
		local origOfferRep = C_QuestOffer.GetQuestOfferMajorFactionReputationRewards;
		C_QuestOffer.GetQuestOfferMajorFactionReputationRewards = function(...)
			if session.active then
				return nil;
			end
			return origOfferRep(...);
		end;
	end

	-- ---- 奖励物品的悬停提示 ----
	-- GameTooltip:SetQuestItem 的实现在这套客户端里不走 C_TooltipInfo（实测证实），
	-- 直读 GetQuestItemInfo / GetQuestItemLink 全局（已代理），链接必须给真正的游戏格式。

	-- 用 itemID 构建真正的游戏物品链接（裸 "item:12110" 无法被提示/聊天解析）
	local function BuildItemLink(itemID, name, quality)
		if not itemID then
			return nil;
		end
		if GetItemInfo then
			local ok, _, link = pcall(GetItemInfo, itemID);
			if ok and type(link) == "string" and link ~= "" then
				return link;
			end
		end
		if C_Item and C_Item.GetItemLink then
			local ok, link = pcall(C_Item.GetItemLink, itemID);
			if ok and type(link) == "string" and link ~= "" then
				return link;
			end
		end
		-- 物品数据未缓存时的兜底：手拼最简链接（客户端解析后会显示真实名字）
		local colorHex = "ffffff";
		local qualityColors = { [0] = "9d9d9d", [1] = "ffffff", [2] = "1eff00", [3] = "0070dd", [4] = "a335ee", [5] = "ff8000" };
		if quality then
			colorHex = qualityColors[quality] or "ffffff";
		end
		return ("|c%s|Hitem:%d:0:0:0:0:0:0:0|h[%s]|h|r"):format(colorHex, itemID, name or ("item:" .. itemID));
	end
	AnJuan_BuildItemLink = BuildItemLink;

	if C_TooltipInfo then
		-- 从日志奖励信息解析 itemID（GetQuestLogRewardInfo / GetQuestLogChoiceInfo 第 6 返回值）
		local function ResolveLogItemID(questInfoType, index)
			local qid = session.qid;
			local itemID, name, quality;
			if questInfoType == "choice" then
				if GetQuestLogChoiceInfo then
					name, _, _, quality, _, itemID = GetQuestLogChoiceInfo(index, qid);
				end
			elseif GetQuestLogRewardInfo then
				name, _, _, quality, _, itemID = GetQuestLogRewardInfo(index, qid);
			end
			if itemID and itemID > 0 then
				return itemID, name, quality;
			end
			return nil;
		end
		AnJuan_ResolveLogItemID = ResolveLogItemID;   -- 供 GetQuestItemLink 代理使用（回调期已赋值）

		if C_TooltipInfo.GetQuestItem then
			local origTIQuestItem = C_TooltipInfo.GetQuestItem;
			AnJuan_Debug_TIQuestItem_Orig = origTIQuestItem;
			C_TooltipInfo.GetQuestItem = function(questInfoType, index)
				if session.active then
					if C_TooltipInfo.GetQuestLogItem then
						local ok, data = pcall(C_TooltipInfo.GetQuestLogItem, questInfoType, index, session.qid);
						if ok and data then
							return data;
						end
					end
					-- 兜底：直接用物品 ID 构建提示
					local itemID = ResolveLogItemID(questInfoType, index);
					if itemID and C_TooltipInfo.GetItemByID then
						local ok2, data2 = pcall(C_TooltipInfo.GetItemByID, itemID);
						if ok2 and data2 then
							return data2;
						end
					end
					return nil;
				end
				return origTIQuestItem(questInfoType, index);
			end;
		end

		if C_TooltipInfo.GetQuestCurrency then
			local origTIQuestCurrency = C_TooltipInfo.GetQuestCurrency;
			C_TooltipInfo.GetQuestCurrency = function(questInfoType, index)
				if session.active then
					if C_TooltipInfo.GetQuestLogCurrency then
						local ok, data = pcall(C_TooltipInfo.GetQuestLogCurrency, questInfoType, index, session.qid);
						if ok and data then
							return data;
						end
					end
					if C_QuestInfoSystem and C_QuestInfoSystem.GetQuestRewardCurrencies and C_TooltipInfo.GetCurrencyByID then
						local list = C_QuestInfoSystem.GetQuestRewardCurrencies(session.qid);
						local info = list and list[index];
						if info and info.currencyID then
							local ok2, data2 = pcall(C_TooltipInfo.GetCurrencyByID, info.currencyID);
							if ok2 and data2 then
								return data2;
							end
						end
					end
					return nil;
				end
				return origTIQuestCurrency(questInfoType, index);
			end;
		end
	end

	-- GameTooltip:SetQuestItem：阅读期间直接接管填充（它的实现在这套客户端上会静默放弃，
	-- 实测：权限正常、调用发生、但原实现 0 行不显示）。用日志数据 + 真实链接自建完整物品提示。
	-- 非阅读期（NPC 对话）原样透传。
	if GameTooltip and GameTooltip.SetQuestItem then
		local origGTSetQuestItem = GameTooltip.SetQuestItem;
		GameTooltip.SetQuestItem = function(self, questInfoType, index, ...)
			if session.active then
				local name, texture, count, quality, isUsable, itemID;
				if questInfoType == "choice" then
					name, texture, count, quality, isUsable, itemID = GetQuestLogChoiceInfo(index, session.qid);
				else
					name, texture, count, quality, isUsable, itemID = GetQuestLogRewardInfo(index, session.qid);
				end

				if name and itemID and itemID > 0 then
					local link = AnJuan_BuildItemLink(itemID, name, quality);
					if link then
						self:SetHyperlink(link);
						self:Show();
						return;
					end
				end

				-- 链接不可用时的兜底：先试物品数据接口，再退纯文本行
				if name then
					self:ClearLines();
					if itemID and C_TooltipInfo and C_TooltipInfo.GetItemByID and self.ProcessTooltipData then
						local okData, data = pcall(C_TooltipInfo.GetItemByID, itemID);
						if okData and data and self:ProcessTooltipData(data) then
							self:Show();
							return;
						end
						self:ClearLines();
					end
					local r, g, b = 1, 1, 1;
					if quality and GetItemQualityColor then
						r, g, b = GetItemQualityColor(quality);
					end
					self:AddLine(name, r, g, b);
					if count and count > 1 then
						self:AddLine(("x %d"):format(count), 1, 1, 1);
					end
					self:Show();
					return;
				end

				self:Hide();
				return;
			end
			return origGTSetQuestItem(self, questInfoType, index, ...);
		end;
	end
end

------------------------------------------------------------------------
-- 借用 Dialogue UI 界面
------------------------------------------------------------------------

local acceptHooked = false;

-- 阅读期间隐藏"已接受任务"灰色按钮：任务已在日志中，再点接受只会误触发 AcceptQuest。
-- 它的确认键（空格）也指向这个按钮，隐藏后空格在该界面自然失效。
local function HookAcceptButton()
	if acceptHooked then
		return;
	end
	local accept = DUIQuestFrame and DUIQuestFrame.AcceptButton;
	if not accept then
		return;
	end
	acceptHooked = true;

	accept:HookScript("OnShow", function(b)
		if session.active then
			b:Disable();
			b:Hide();
		end
	end);
end

-- 阅读结束检测：它的 OnHide 脚本会被内部防重入机制（GhostCatcher）整体替换，
-- HookScript 挂上去的钩子在第一次关窗时就会被抹掉，所以只能轮询。
local sessionWatcher;
local function EnsureSessionWatcher()
	if sessionWatcher then
		return;
	end
	sessionWatcher = C_Timer.NewTicker(0.4, function()
		if session.active and DUIQuestFrame and not DUIQuestFrame:IsShown() then
			session.active = false;
			session.qid = nil;
			session.skipGuard = nil;
			sessionWatcher:Cancel();
			sessionWatcher = nil;
		end
	end);
end

local function StartReading(questID)
	if session.active then
		-- 上一次阅读没有正常关闭（界面没弹出来的场景）时自愈
		if DUIQuestFrame and not DUIQuestFrame:IsShown() then
			session.active = false;
			session.qid = nil;
		else
			return;
		end
	end
	if not DUIQuestFrame or not DUIQuestFrame.ShowUI then
		print("|cffff2020[案卷]|r 未找到 Dialogue UI 的界面框架，无法阅读。");
		return;
	end

	-- 保证日志侧接口（GetQuestLogQuestText 等）指向这个任务：
	-- 现代选择（SetSelectedQuest）与经典选择（SelectQuestLogEntry）都要设置，
	-- 日志接口在这套客户端上两套都有引用
	if C_QuestLog.SetSelectedQuest then
		C_QuestLog.SetSelectedQuest(questID);
	end
	local logIndex = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID);
	if logIndex and SelectQuestLogEntry then
		SelectQuestLogEntry(logIndex);
	end

	session.active = true;
	session.qid = questID;
	OpenWindow(0.8);

	-- 不走 ShowUI：它内部还有载入中/过场等守卫，命中会整页静默跳过。
	-- 我们始终处于"已接取"状态，直接调渲染入口并手动起窗。
	local f = DUIQuestFrame;
	local ok, err = xpcall(function()
		f.handler = "HandleQuestDetail";
		f.handlerArgs = {};
		local shouldShow = f:HandleQuestDetail(false);
		if (not shouldShow) and session.active then
			-- 命中了它顶部的"自动接取"守卫（探索地图类任务在名单里）：
			-- 守卫只读一次 GetQuestID，重试时让这次调用返回 0 绕过。
			-- 该守卫分支在"已接取"状态下无任何副作用，重试安全。
			session.skipGuard = true;
			shouldShow = f:HandleQuestDetail(false);
		end
		if shouldShow and not f:IsShown() then
			f:PlayIntroAnimation();
			f:Show();
			f.hasInteraction = true;
		end
		return shouldShow
	end, function(e)
		return tostring(e) .. "  位置：" .. debugstack(2, 1, 0);
	end);

	session.skipGuard = nil;

	if not ok then
		session.active = false;
		session.qid = nil;
		print("|cffff2020[案卷]|r 阅读失败：" .. err);
		return;
	end

	if not DUIQuestFrame:IsShown() then
		session.active = false;
		session.qid = nil;
		print("|cffffd100[案卷]|r 界面未能渲染，无法阅读该任务。");
		return;
	end

	HookAcceptButton();
	EnsureSessionWatcher();

	-- 预热物品缓存：聊天链接（shift+点击）必须用原生 GetItemInfo 链接才能正常发送，
	-- 等缓存填好后代理自然返回原生格式
	C_Timer.After(0.3, function()
		if not (session.active and session.qid) then
			return;
		end
		local qid = session.qid;
		local numRewards = GetNumQuestLogRewards and GetNumQuestLogRewards(qid) or 0;
		for i = 1, numRewards do
			local itemID = select(6, GetQuestLogRewardInfo(i, qid));
			if itemID and itemID > 0 then
				GetItemInfo(itemID);
			end
		end
		local numChoices = GetNumQuestLogChoices and GetNumQuestLogChoices(qid) or 0;
		for i = 1, numChoices do
			local itemID = select(6, GetQuestLogChoiceInfo(i, qid));
			if itemID and itemID > 0 then
				GetItemInfo(itemID);
			end
		end
	end);

	if DUIQuestFrame.AcceptButton then
		DUIQuestFrame.AcceptButton:Disable();
		DUIQuestFrame.AcceptButton:Hide();
	end
end

------------------------------------------------------------------------
-- 右侧任务跟踪条：每个任务圆钮旁的"阅"按钮（点击直接打开阅读大窗）
------------------------------------------------------------------------

-- "阅"按钮可选图标：/anjuan icon 查看列表，/anjuan icon <序号> 换用并保存
local TRACKER_ICONS = {
	{ tex = "Interface\\Icons\\INV_Misc_Book_11",          name = "棕色书本" },
	{ tex = "Interface\\Icons\\INV_Misc_Book_09",          name = "深色书本" },
	{ tex = "Interface\\Icons\\INV_Scroll_03",             name = "蓝色卷轴" },
	{ tex = "Interface\\Icons\\INV_Scroll_04",             name = "羊皮卷轴" },
	{ tex = "Interface\\Icons\\INV_Misc_Note_01",          name = "便签纸" },
	{ tex = "Interface\\QuestFrame\\UI-QuestLog-BookIcon", name = "任务日志书封" },
	{ tex = "Interface\\GossipFrame\\AvailableQuestIcon",  name = "黄色叹号气泡" },
	{ tex = "Interface\\GossipFrame\\ActiveQuestIcon",     name = "灰色问号气泡" },
};

local trackerButtons = {};   -- [block] = 按钮

local function GetTrackerIcon()
	return TRACKER_ICONS[AnJuanDB and AnJuanDB.trackerIcon or 6] or TRACKER_ICONS[6];
end

local function ApplyTrackerIcon(btn)
	if btn and btn.Display and btn.Display.Icon then
		btn.Display.Icon:SetTexture(GetTrackerIcon().tex);
		btn.Display.Icon:SetSize(18, 18);
	end
end

local function SetTrackerIcon(idx)
	if not (AnJuanDB and TRACKER_ICONS[idx]) then
		return;
	end
	AnJuanDB.trackerIcon = idx;
	for _, btn in pairs(trackerButtons) do
		ApplyTrackerIcon(btn);
	end
	print(("|cff7fff7f[案卷]|r 图标已换成 #%d %s（已保存，/anjuan icon 查看全部）。"):format(idx, TRACKER_ICONS[idx].name));
end

local function EnsureTrackerReadButton(block, poiButton, questID)
	local btn = block.AnJuanTrackerButton;
	if not btn then
		-- 使用暴雪同款 POI 圆钮模板：圆环、悬停光晕、按下态与原生完全一致，
		-- 内部图标换成书本，语义为"阅读"，区别于旁边的"..."圆钮
		btn = CreateFrame("Button", nil, block, "POIButtonTemplate");
		btn:RegisterForClicks("LeftButtonUp");
		-- 摘掉它的地图联动脚本（超级跟踪/高亮管理），只留视觉层
		btn:SetScript("OnShow", nil);
		btn:SetScript("OnHide", nil);
		btn:SetScript("OnMouseDown", nil);
		btn:SetScript("OnMouseUp", nil);
		btn:SetScript("OnClick", function(b)
			PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON);
			StartReading(b.questID);
		end);
		btn:SetScript("OnEnter", function(b)
			b.HighlightTexture:Show();
			GameTooltip:SetOwner(b, "ANCHOR_RIGHT");
			GameTooltip:SetText(C_QuestLog.GetTitleForQuestID(b.questID) or "任务");
			GameTooltip:AddLine("左键：用 Dialogue UI 的大界面阅读该任务。", 1, 1, 1);
			GameTooltip:Show();
		end);
		btn:SetScript("OnLeave", function(b)
			b.HighlightTexture:Hide();
			GameTooltip:Hide();
		end);
		if btn.Display and btn.Display.Icon then
			ApplyTrackerIcon(btn);
		end
		block.AnJuanTrackerButton = btn;
		trackerButtons[block] = btn;
	end

	btn.questID = questID;
	btn:SetFrameLevel(poiButton:GetFrameLevel() + 1);
	btn:ClearAllPoints();
	btn:SetPoint("TOPRIGHT", poiButton, "TOPLEFT", -2, 0);
	btn:Show();
end

do
	-- ObjectiveTrackerQuestPOIBlockMixin 是所有任务块共享的 mixin（暴雪接口先于本插件加载）
	local mixin = ObjectiveTrackerQuestPOIBlockMixin;
	if mixin then
		-- 每次布局放置圆钮后，确保"阅"按钮存在并贴在其左侧
		hooksecurefunc(mixin, "AddPOIButton", function(block)
			if block.poiButton and block.poiQuestID then
				EnsureTrackerReadButton(block, block.poiButton, block.poiQuestID);
			end
		end);
		-- 任务块释放（取消跟踪）时收起按钮
		hooksecurefunc(mixin, "CheckAndReleasePOIButton", function(block)
			if block.AnJuanTrackerButton then
				block.AnJuanTrackerButton:Hide();
			end
		end);
	end
end

------------------------------------------------------------------------
-- 任务日志里的"阅读"按钮（详情页"后退"右侧）
------------------------------------------------------------------------

local function SetupLogButton()
	local questsFrame = QuestMapFrame and QuestMapFrame.QuestsFrame;
	local details = questsFrame and questsFrame.DetailsFrame;
	local backFrame = details and details.BackFrame;
	local backButton = backFrame and backFrame.BackButton;
	if not backButton then
		return false;
	end
	if backFrame.AnJuanReadButton then
		return true;
	end

	local btn = CreateFrame("Button", "AnJuanReadButton", backFrame, "UIPanelButtonTemplate");
	btn:SetSize(90, 22);
	btn:SetText("阅读");
	btn:SetPoint("LEFT", backButton, "RIGHT", 6, 0);
	btn:SetScript("OnClick", function()
		if session.active then
			-- 上一次阅读没有正常关闭时自愈
			if DUIQuestFrame and not DUIQuestFrame:IsShown() then
				session.active = false;
				session.qid = nil;
			else
				return;
			end
		end
		local qid = details.questID;
		if not qid then
			print("|cffffd100[案卷]|r 先点选一个任务，再点「阅读」。");
			return;
		end
		StartReading(qid);
	end);
	btn:SetScript("OnEnter", function(b)
		GameTooltip:SetOwner(b, "ANCHOR_TOP");
		GameTooltip:SetText("阅读");
		GameTooltip:AddLine("用 Dialogue UI 的大界面阅读该任务。", 1, 1, 1);
		GameTooltip:Show();
	end);
	btn:SetScript("OnLeave", function()
		GameTooltip:Hide();
	end);

	backFrame.AnJuanReadButton = btn;
	return true;
end

------------------------------------------------------------------------
-- 事件与命令
------------------------------------------------------------------------

local disabled = not loadOrderOK;

local eventFrame = CreateFrame("Frame");
eventFrame:RegisterEvent("ADDON_LOADED");
eventFrame:RegisterEvent("PLAYER_LOGIN");
eventFrame:RegisterEvent("QUEST_ITEM_UPDATE");
eventFrame:SetScript("OnEvent", function(_, event, arg1)
	if event == "ADDON_LOADED" then
		if arg1 == ADDON_NAME then
			AnJuanDB = AnJuanDB or {};
			AnJuanDB.trackerIcon = AnJuanDB.trackerIcon or 6;   -- 默认：任务日志书封
		end
		return;
	end

	if disabled then
		eventFrame:UnregisterAllEvents();
		return;
	end

	if event == "PLAYER_LOGIN" then
		-- 依赖检测：没装 / 没启用 Dialogue UI 则不启动（TOC 不能声明依赖，否则整包加载失败，
		-- 这里用运行时检测来落实"没装就不启动"）
		if not (C_AddOns.IsAddOnLoaded("DialogueUI") and DUIQuestFrame) then
			disabled = true;
			eventFrame:UnregisterAllEvents();
			print("|cff7f7f7f[案卷]|r 未检测到 Dialogue UI，本插件不启动。");
			return;
		end

		if SetupLogButton() then
			print(("|cff7fff7f[案卷 v%s]|r 已开启：任务日志详情页点「阅读」即可。/anjuan 阅读当前选中任务。"):format(C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version") or "?"));
		else
			print("|cffffd100[案卷]|r 未找到任务日志详情页按钮锚点（界面结构可能变化）。");
		end

	elseif event == "QUEST_ITEM_UPDATE" and session.active then
		-- 它的奖励区会在该事件后延迟 0.5s 重渲染，重新开窗盖住
		OpenWindow(1.5);
	end
end);

-- 诊断：逐层打印悬停提示链路的数据取值，用于定位提示不显示的问题
local function RunDiagnostics()
	print("== 案卷诊断 ==");
	print(("session: active=%s qid=%s disabled=%s"):format(tostring(session.active), tostring(session.qid), tostring(disabled)));
	if not C_TooltipInfo then
		print("C_TooltipInfo 不存在（客户端差异）");
		return;
	end
	print(("C_TooltipInfo.GetQuestItem 已代理=%s  GetQuestLogItem=%s  GetQuestLogCurrency=%s"):format(
		tostring(AnJuan_Debug_TIQuestItem_Orig ~= nil and C_TooltipInfo.GetQuestItem ~= AnJuan_Debug_TIQuestItem_Orig),
		tostring(C_TooltipInfo.GetQuestLogItem ~= nil),
		tostring(C_TooltipInfo.GetQuestLogCurrency ~= nil)));

	local qid = C_QuestLog.GetSelectedQuest();
	print(("selectedQuest=%s"):format(tostring(qid)));
	if not qid or qid == 0 then
		return;
	end

	local numRewards = GetNumQuestLogRewards and GetNumQuestLogRewards(qid);
	local numChoices = GetNumQuestLogChoices and GetNumQuestLogChoices(qid);
	print(("GetNumQuestLogRewards=%s  GetNumQuestLogChoices=%s"):format(tostring(numRewards), tostring(numChoices)));

	local function ProbeReward(label, questInfoType, index)
		local name, _, count, quality, _, itemID;
		if questInfoType == "choice" then
			name, _, count, quality, _, itemID = GetQuestLogChoiceInfo(index, qid);
		else
			name, _, count, quality, _, itemID = GetQuestLogRewardInfo(index, qid);
		end
		print(("%s#%d: name=%s count=%s quality=%s itemID=%s"):format(label, index, tostring(name), tostring(count), tostring(quality), tostring(itemID)));

		local ok, link = pcall(orig.GetQuestItemLink, questInfoType, index, qid);
		print(("  GetQuestItemLink 3参: ok=%s link=%s"):format(tostring(ok), tostring(link)));

		if C_TooltipInfo.GetQuestLogItem then
			local ok3, td = pcall(C_TooltipInfo.GetQuestLogItem, questInfoType, index, qid);
			print(("  GetQuestLogItem: ok=%s type=%s lines=%s"):format(tostring(ok3), tostring(type(td)), tostring(td and td.lines and #td.lines)));
		end
	end

	if numRewards and numRewards > 0 then
		for i = 1, numRewards do
			ProbeReward("奖励", "reward", i);
		end
	end
	if numChoices and numChoices > 0 then
		for i = 1, numChoices do
			ProbeReward("可选", "choice", i);
		end
	end

	if AnJuan_Debug_TIQuestItem_Orig then
		local ok4, td2 = pcall(AnJuan_Debug_TIQuestItem_Orig, "reward", 1);
		print(("原版 GetQuestItem(\"reward\",1): ok=%s type=%s lines=%s"):format(
			tostring(ok4), tostring(type(td2)), tostring(td2 and td2.lines and #td2.lines)));
	end

	-- 链接代理实际返回值：shift+点击插入聊天框的就是这个字符串
	if session.active then
		local okL, linkText = pcall(_G.GetQuestItemLink, "choice", 1);
		print(("链接代理 GetQuestItemLink(\"choice\",1): ok=%s len=%s 内容=%s"):format(
			tostring(okL), tostring(linkText and #linkText), tostring(linkText)));
	else
		print("链接代理探测需在阅读状态下执行（先点「阅读」再 /anjuan test）");
	end
end

SLASH_ANJUAN1 = "/anjuan";
SLASH_ANJUAN2 = "/aj";
SlashCmdList["ANJUAN"] = function(msg)
	msg = strtrim(msg or "");
	if msg == "test" then
		RunDiagnostics();
		return;
	end
	if msg == "icon" then
		print("“阅”按钮可选图标：");
		for i, info in ipairs(TRACKER_ICONS) do
			print(("  %d. %s%s"):format(i, info.name, (GetTrackerIcon() == info) and "（当前）" or ""));
		end
		print("用法：/anjuan icon <序号> 换图标，选择自动保存并立即生效。");
		return;
	end
	local idx = tonumber(msg:match("^icon%s+(%d+)$"));
	if idx then
		if TRACKER_ICONS[idx] then
			SetTrackerIcon(idx);
		else
			print(("|cffffd100[案卷]|r 序号范围是 1-%d，/anjuan icon 查看列表。"):format(#TRACKER_ICONS));
		end
		return;
	end
	if disabled then
		print("|cffff2020[案卷]|r 未检测到 Dialogue UI，本插件不启动。");
		return;
	end
	local qid = C_QuestLog.GetSelectedQuest();
	if not qid or qid == 0 then
		print("|cffffd100[案卷]|r 当前没有选中的任务。");
		return;
	end
	StartReading(qid);
end;
