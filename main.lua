---@diagnostic disable:trailing-space
local OOP = require"Moonrise.OOP"
local Stream = require"Moonrise.Stream"
local Adapt = require"Moonrise.Adapt"
local Pretty = require"Moonrise.Tools.Pretty"

local Font

local CharWidth, CharHeight
local CharGrid, ColorGrid, BreakpointGrid
local CharMap

local GrammarLines = {}
local CamX, CamY, Cam2X, Cam2Y, Cam3X, Cam3Y
local Zoom

local MIN_ZOOM, MAX_ZOOM

local HorizontalDivide = 1/2
local StepsPerFrame = 64

local function CreateParser(GrammarModule, InputPath)
	local InputFile = io.open(InputPath, "r")
	assert(InputFile, "Couldn't open input")
	
	local aaa = InputFile:read"a"
	print(aaa)
	local ReadBuffer = Stream.String(aaa)
	ReadBuffer:Goto(1)
	ReadBuffer:Optimize()
	
	local Grammar = require(GrammarModule)
	
	local ReadState = Adapt.Execution.State(Grammar, ReadBuffer)
	ReadState.Wrapper = function (CurrentState, Pattern, Method, Argument)
		coroutine.yield("Enter", CurrentState, Pattern, Method, Argument)
		local Success, Result
		if Method == "Raise" then
			Success, Result = Pattern:Raise(CurrentState, Argument)
		elseif Method == "Lower" then
			Success, Result = Pattern:Lower(CurrentState, Argument)
		else
			error"Invalid Method"
		end
		coroutine.yield("Exit", CurrentState, Pattern, Method, Argument, Success, Result)
		return Success, Result
	end
	ReadState:Optimize()
	ReadState:Link(Grammar)
	return ReadState, coroutine.create(
		function(Method, Argument)
			coroutine.yield("Start", ReadState, Grammar, Method, Argument)
			local Success, Result = Adapt.Execution.Recurse(ReadState, "Raise", ReadState.Root)
			coroutine.yield("Finish", ReadState, Grammar, Method, Argument, Success, Result)
		end
	)
end

local ParserState, ParserRoutine = CreateParser(
	arg[2] or error"Provide grammar module",
	arg[3] or error"Provide input path"
)

function love.load()
	love.keyboard.setKeyRepeat(true)
	Font = love.graphics.newFont("Font.ttf", 12)

	CharWidth  = Font:getWidth("A")
	CharHeight = Font:getHeight()


	CharGrid  = {{}}
	ColorGrid = {}
	BreakpointGrid = {}
	CharMap = {}
	local Row = 1
	local Column = 1
	ParserState.Buffer:Goto(1)
	for Index = 1, ParserState.Buffer:Size() do
		local Char = ParserState.Buffer:Read(1)
		CharMap[Index] = {Row, Column}
		if Char == "\n" then
			Row = Row + 1
			CharGrid[Row] = {}
			Column = 1
		elseif Char == "\t" then
			Column = Column + 4
		else
			CharGrid[Row][Column] = Char
			Column = Column + 1
		end
	end
	ParserState.Buffer:Goto(1)

	CamX, CamY, Cam2X, Cam2Y, Cam3X, Cam3Y = 0, 0, 0, 0, 0, 0
	Zoom = 1

	MIN_ZOOM = 0.75
	MAX_ZOOM = 1.5
end

local StepExecution = false
local ShouldStopStepping = function() return true end

local PositionStack = {}
local PathStack = {}
local PatternStack = {}
local ActivePatterns = {}
local ColorCursor = 1

---@param Node Adapt.Transform.Base
---@param Indent any
local function CalculateGrammarView(Key, Node, Indent)
	table.insert(
		GrammarLines, {
			([[%s%s%s = %s]]):format(
				string.rep("  ", Indent), 
				(ActivePatterns[Node] ~= nil) and (tostring(ActivePatterns[Node]) .." -> ") or "",
				Key, 
				OOP.Reflection.Type.Of(Adapt.Transform.Grammar, Node) and "Grammar" or Pretty.ToString(
					Node, {
						Colorized = false;
						Multiline = false;
						ObjectMode = "Print";
						Override = {};
						SkipCache = false;
						SkipNumericKeys = false;
						SkipRootBookends = false;
					}
				)
			), ActivePatterns[Node]
		}
	)
	if OOP.Reflection.Type.Of(Adapt.Transform.Compound, Node) then
		---@cast Node Adapt.Transform.Compound
		table.insert(
			GrammarLines, {
				([[%s{]]):format(string.rep("  ", Indent)),
				false
			}
		)
		for Name, Child in pairs(Node.Children) do
			CalculateGrammarView(Name, Child, Indent+1)
		end
		table.insert(
			GrammarLines, {
				([[%s}]]):format(string.rep("  ", Indent)),
				false
			}
		)
	end
end

local function RecalculateGrammarView()
	GrammarLines = {}
	CalculateGrammarView("Root", ParserState.Root, 0)
	--[[for _, Line in pairs(GrammarLines) do
		print(Line[1])
	end]]
end

RecalculateGrammarView()


local function OnEnter(Pattern)
	table.insert(PathStack, ParserState.NameMap[Pattern])
	table.insert(PatternStack, Pattern)
	ActivePatterns[Pattern] = #PatternStack
	local LastCursor = ColorCursor
	ColorCursor = ParserState:Position()
	table.insert(PositionStack, ColorCursor)
	if LastCursor < ColorCursor then
		ColorCursor, LastCursor = LastCursor, ColorCursor
	end
	for Index = ColorCursor, LastCursor do
		local CharPos = CharMap[Index] or CharMap[#CharMap]
		ColorGrid[CharPos[1]] = ColorGrid[CharPos[1]] or {}
		ColorGrid[CharPos[1]][CharPos[2]] = {0.5,0.5,0}
	end
end

local ResultsGrid = {}
local function OnExit(Pattern, Success, Result)
	ActivePatterns[Pattern] = nil
	table.remove(PathStack)
	table.remove(PatternStack)
	local LastCursor = ColorCursor
	ColorCursor = table.remove(PositionStack)
	for Index = ColorCursor, LastCursor do
		local CharPos = CharMap[Index] or CharMap[#CharMap]
		ColorGrid[CharPos[1]][CharPos[2]] = Success and {0,0.5,0} or {0.5,0,0}
	end
	if Success then
		local CharPos = CharMap[ColorCursor] or CharMap[#CharMap]
		ResultsGrid[CharPos[1]] = ResultsGrid[CharPos[1]] or {}
		ResultsGrid[CharPos[1]][CharPos[2]] = Result
	end
end

function love.keypressed(Key, _, _)
	if Key == "=" or Key == "+" then
		StepsPerFrame = StepsPerFrame * 2
		--Zoom = math.min(MAX_ZOOM, Zoom + 2 * dt)
	elseif Key == "-" then
		StepsPerFrame = math.max(1, StepsPerFrame / 2)
		--Zoom = math.max(MIN_ZOOM, Zoom - 2 * dt)
	elseif Key == "r" then
		ParserState, ParserRoutine = CreateParser(
			arg[2] or error"Provide grammar module",
			arg[3] or error"Provide input path"
		)
		PositionStack = {}
		PathStack = {}
		PatternStack = {}
		ColorCursor = 1
		ColorGrid = {}
	elseif coroutine.status(ParserRoutine) ~= "dead" then
		if Key == "n" then
			StepExecution = true
			function ShouldStopStepping()
				return true
			end
		elseif Key == "o" then
			local TargetPattern = PatternStack[#PatternStack]
			StepExecution = true
			function ShouldStopStepping(Action, Pattern)
				return Action == "Exit" and Pattern == TargetPattern
			end
		elseif Key == "e" then
			StepExecution = true
			function ShouldStopStepping(Action, _, Success)
				return Action == "Exit" and not Success
			end
		elseif Key == "b" then
			StepExecution = true
			function ShouldStopStepping(Action)
				local At = ParserState:Position()
				local CharPos = CharMap[At] or CharMap[#CharMap]
				Row, Column = CharPos[1], CharPos[2]
				if (Action == "Enter") and (BreakpointGrid[Row] or {})[Column] then
					BreakpointGrid[Row][Column] = nil
					return true
				end
			end
		end
	end
end

local function DrawText()
	love.graphics.push()
	love.graphics.translate(-CamX, -CamY)
	local screen_w = love.graphics.getWidth()
	local screen_h = love.graphics.getHeight()

	local start_col = math.max(1, math.floor(CamX / CharWidth) + 1)
	local end_col	= math.ceil((CamX + screen_w) / CharWidth)

	local start_row = math.max(1, math.floor(CamY / CharHeight) + 1)
	local end_row	= math.ceil((CamY + screen_h) / CharHeight)

	local W, H = love.graphics.getDimensions()
	love.graphics.setScissor(0,0,W*HorizontalDivide,H/2)
	for row = start_row, end_row do
		local y = (row - 1) * CharHeight

		for col = start_col, end_col do
			local x = (col - 1) * CharWidth
			local IsBreakpoint = (BreakpointGrid[row] or {})[col] or false
			local c 
			if IsBreakpoint then
				c = {0,0,0.5}
			else
				c = (ColorGrid[row] or {})[col] or {0,0,0}
			end
			love.graphics.setColor(c[1], c[2], c[3])
			love.graphics.rectangle("fill", x, y, CharWidth, CharHeight)

			love.graphics.setColor(1, 1, 1)
			love.graphics.print((CharGrid[row] or {})[col] or " ", math.floor(x), math.floor(y))
		end
	end
	love.graphics.setScissor()
	love.graphics.pop()
end

local function GetCell(x, y)
	local grid_x = x + CamX
	local grid_y = y + CamY
	
	local row = math.floor(grid_y / CharHeight) + 1
	local col = math.floor(grid_x / CharWidth) + 1
	return row, col
end

local ExitResultString
function love.mousepressed(x, y, button, _, _)
	if button == 1 then
		local W = love.graphics.getWidth()
		if x < W * HorizontalDivide then
			local row, col = GetCell(x,y)	
			if CharGrid[row] and CharGrid[row][col] then
				BreakpointGrid[row] = BreakpointGrid[row] or {}
				if BreakpointGrid[row][col] then
					BreakpointGrid[row][col] = nil
				else
					BreakpointGrid[row][col] = true
				end
			end
		end
	elseif button == 2 then
		local W = love.graphics.getWidth()
		if x < W * HorizontalDivide then
			local row, col = GetCell(x,y)
			if ResultsGrid[row] and ResultsGrid[row][col] then
				ExitResultString = Pretty.ToString(ResultsGrid[row][col])
			end
		end
	end
end

function love.update(dt)
	local speed = 400

	if love.keyboard.isDown("d") then CamX = CamX + speed * dt end
	if love.keyboard.isDown("a") then CamX = CamX - speed * dt end
	if love.keyboard.isDown("s") then CamY = CamY + speed * dt end
	if love.keyboard.isDown("w") then CamY = CamY - speed * dt end
	if CamX < 0 then
		CamX = 0
	end
	if CamY < 0 then
		CamY = 0
	end
	
	if love.keyboard.isDown("right") then Cam2X = Cam2X + speed * dt end
	if love.keyboard.isDown("left") then Cam2X = Cam2X - speed * dt end
	if love.keyboard.isDown("down") then Cam2Y = Cam2Y + speed * dt end
	if love.keyboard.isDown("up") then Cam2Y = Cam2Y - speed * dt end
	if Cam2X < 0 then
		Cam2X = 0
	end
	if Cam2Y < 0 then
		Cam2Y = 0
	end
	
	if love.keyboard.isDown("kp6") then Cam3X = Cam3X + speed * dt end
	if love.keyboard.isDown("kp4") then Cam3X = Cam3X - speed * dt end
	if love.keyboard.isDown("kp2") then Cam3Y = Cam3Y + speed * dt end
	if love.keyboard.isDown("kp8") then Cam3Y = Cam3Y - speed * dt end
	if Cam3X < 0 then
		Cam3X = 0
	end
	if Cam3Y < 0 then
		Cam3Y = 0
	end

	if StepExecution then
		local _, Action, Pattern, Success
		local Counter = 0
		local StopStepping
		repeat
			Counter = Counter + 1
			_, Action, _, Pattern, _, _, Success, Result = coroutine.resume(ParserRoutine)
			if Action == "Enter" then
				OnEnter(Pattern)
			elseif Action == "Exit" then
				OnExit(Pattern, Success, Result)
			end
			StopStepping = ShouldStopStepping(Action, Pattern, Success) or coroutine.status(ParserRoutine) == "dead"
		until StopStepping or Counter == StepsPerFrame
		RecalculateGrammarView()
		if ExitResult then
			ExitResultString = Pretty.ToString(ExitResult)
		end
		if StopStepping then
			StepExecution = false
		end
	end
end

function love.wheelmoved(_, y)
	if y > 0 then
		Zoom = math.min(MAX_ZOOM, Zoom * 1.1)
	elseif y < 0 then
		Zoom = math.max(MIN_ZOOM, Zoom / 1.1)
	end
	Font = love.graphics.newFont("Font.ttf", math.floor(12*Zoom))
	CharWidth  = Font:getWidth("A")
	CharHeight = Font:getHeight()
end

function love.draw()
	love.graphics.setFont(Font)
	local W, H = love.graphics.getDimensions()

	love.graphics.clear(0.5, 0, 0.5)
	DrawText()
	love.graphics.push()
	love.graphics.setScissor(0,H/2,W*HorizontalDivide,H/2)
	love.graphics.print(
		ExitResultString or "Empty",
		0, math.floor(H/2)
	)
	love.graphics.setScissor()
	love.graphics.pop()
	love.graphics.push()
	love.graphics.translate(-Cam2X,-Cam2Y)
	love.graphics.setScissor(W*HorizontalDivide,0,W-W*HorizontalDivide,H/2)
	local Offset = 0
	for Index, Line in pairs(PathStack) do
		love.graphics.print(
			tostring(Index) .." -> ".. Line,
			math.floor(W*HorizontalDivide), math.floor(Offset)
		)
		Offset = Offset + CharHeight
	end
	love.graphics.pop()
	love.graphics.push()
	love.graphics.translate(-Cam3X, -Cam3Y)
	love.graphics.setScissor(W*HorizontalDivide,H/2,W-W*HorizontalDivide,H/2)
	--love.graphics.clear(0, 0, 0)
	Offset = 0
	for _, Line in pairs(GrammarLines) do
		if Line[2] then
			love.graphics.setColor(0.5,0.5,0,1)
			love.graphics.rectangle("fill", math.floor(W*HorizontalDivide), math.floor(H/2+Offset), Font:getWidth(Line[1]), CharHeight)
			love.graphics.setColor(1,1,1)
		end
		love.graphics.print(
			Line[1],
			math.floor(W*HorizontalDivide), math.floor(H/2+Offset)
		)
		Offset = Offset + CharHeight
	end
	love.graphics.setScissor()
	love.graphics.pop()
end
