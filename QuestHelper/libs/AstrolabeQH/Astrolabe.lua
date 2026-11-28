--[[
Name: AstrolabeQH
Revision: $Rev: 92 $
$Date: 2008-10-05 17:22:44 -0700 (Sun, 05 Oct 2008) $
Author(s): Esamynn (esamynn at wowinterface.com), Zorba (see questhelper docs)
Inspired By: Gatherer by Norganna
             MapLibrary by Kristofer Karlsson (krka at kth.se)
Documentation: http://wiki.esamynn.org/Astrolabe
SVN: http://svn.esamynn.org/astrolabe/
Description:
	This is a library for the World of Warcraft UI system to place
	icons accurately on both the Minimap and on Worldmaps.  
	This library also manages and updates the position of Minimap icons 
	automatically.  

  Modified to support Death Knight starting zone.
  
Copyright (C) 2006-2008 James Carrothers

License:
	This library is free software; you can redistribute it and/or
	modify it under the terms of the GNU Lesser General Public
	License as published by the Free Software Foundation; either
	version 2.1 of the License, or (at your option) any later version.

	This library is distributed in the hope that it will be useful,
	but WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
	Lesser General Public License for more details.

	You should have received a copy of the GNU Lesser General Public
	License along with this library; if not, write to the Free Software
	Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA

Note:
	This library's source code is specifically designed to work with
	World of Warcraft's interpreted AddOn system.  You have an implicit
	licence to use this library with these facilities since that is its
	designated purpose as per:
	http://www.fsf.org/licensing/licenses/gpl-faq.html#InterpreterIncompat
]]

QuestHelper_File["AstrolabeQH/Astrolabe.lua"] = "1.4.1"
QuestHelper_Loadtime["AstrolabeQH/Astrolabe.lua"] = GetTime()

-- WARNING!!!
-- DO NOT MAKE CHANGES TO THIS LIBRARY WITHOUT FIRST CHANGING THE LIBRARY_VERSION_MAJOR
-- STRING (to something unique) OR ELSE YOU MAY BREAK OTHER ADDONS THAT USE THIS LIBRARY!!!
local LIBRARY_VERSION_MAJOR = "Astrolabe-0.4-QuestHelper"
local LIBRARY_VERSION_MINOR = 105 -- this is a completely randomly chosen number, the only point being that it was larger than the original 92 and larger than the later 100

if not DongleStub then error(LIBRARY_VERSION_MAJOR .. " requires DongleStub.") end
if not DongleStub:IsNewerVersion(LIBRARY_VERSION_MAJOR, LIBRARY_VERSION_MINOR) then return end

local Astrolabe = {};

local Minimap = _G.Minimap

-- define local variables for Data Tables (defined at the end of this file)
local WorldMapSize, MinimapSize, ValidMinimapShapes, VirtualContinentIndexes;

function Astrolabe:GetVersion()
	return LIBRARY_VERSION_MAJOR, LIBRARY_VERSION_MINOR;
end


--------------------------------------------------------------------------------------------------------------
-- Config Constants
--------------------------------------------------------------------------------------------------------------

local configConstants = { 
	MinimapUpdateMultiplier = true, 
}

-- this constant is multiplied by the current framerate to determine
-- how many icons are updated each frame
Astrolabe.MinimapUpdateMultiplier = 1;


--------------------------------------------------------------------------------------------------------------
-- Working Tables
--------------------------------------------------------------------------------------------------------------

Astrolabe.LastPlayerPosition = { 0, 0, 0, 0 };
Astrolabe.MinimapIcons = {};
Astrolabe.IconsOnEdge = {};
Astrolabe.IconsOnEdge_GroupChangeCallbacks = {};

Astrolabe.MinimapIconCount = 0
Astrolabe.ForceNextUpdate = false;
Astrolabe.IconsOnEdgeChanged = false;

-- This variable indicates whether we know of a visible World Map or not.  
-- The state of this variable is controlled by the AstrolabeMapMonitor library.  
Astrolabe.WorldMapVisible = false;

local AddedOrUpdatedIcons = {}
local MinimapIconsMetatable = { __index = AddedOrUpdatedIcons }


--------------------------------------------------------------------------------------------------------------
-- Local Pointers for often used API functions
--------------------------------------------------------------------------------------------------------------

local twoPi = math.pi * 2;
local atan2 = math.atan2;
local sin = math.sin;
local cos = math.cos;
local abs = math.abs;
local sqrt = math.sqrt;
local min = math.min
local max = math.max
local yield = coroutine.yield
local GetFramerate = GetFramerate


--------------------------------------------------------------------------------------------------------------
-- Internal Utility Functions
--------------------------------------------------------------------------------------------------------------

local function assert(level,condition,message)
	if not condition then
		error(message,level)
	end
end

local function argcheck(value, num, ...)
	assert(1, type(num) == "number", "Bad argument #2 to 'argcheck' (number expected, got " .. type(level) .. ")")
	
	for i=1,select("#", ...) do
		if type(value) == select(i, ...) then return end
	end
	
	local types = strjoin(", ", ...)
	local name = string.match(debugstack(2,2,0), ": in function [`<](.-)['>]")
	error(string.format("Bad argument #%d to 'Astrolabe.%s' (%s expected, got %s)", num, name, types, type(value)), 3)
end

local function getContPosition( zoneData, z, x, y )
	if ( z ~= 0 ) then
		zoneData = zoneData[z];
    if not zoneData then return end
		x = x * zoneData.width + zoneData.xOffset;
		y = y * zoneData.height + zoneData.yOffset;
	else
		x = x * zoneData.width;
		y = y * zoneData.height;
	end
	return x, y;
end

--------------------------------------------------------------------------------------------------------------
-- Virtual Continent Functions
--------------------------------------------------------------------------------------------------------------

function Astrolabe:GetCurrentVirtualMapCZ()
  local C, Z = GetCurrentMapContinent(), GetCurrentMapZone();
  if C == -1 and Z == 0 then
    -- welllllp
    local mapname = GetMapInfo()
    if VirtualContinentIndexes[mapname] and GetCurrentMapDungeonLevel() == 0 then
      C = VirtualContinentIndexes[mapname]
      Z = 1
    elseif mapname and VirtualContinentIndexes[mapname .. GetCurrentMapDungeonLevel()] then
      C = VirtualContinentIndexes[mapname .. GetCurrentMapDungeonLevel()]
      Z = 1
    elseif mapname == "CoTStratholme" and GetCurrentMapDungeonLevel() == 0 then
      -- why do you gotta make me angry, baby
      C = VirtualContinentIndexes["CoTStratholme2"]
      Z = 1
    end
  end
  return C, Z
end

function Astrolabe:GetCurrentVirtualMapContinent() local C, Z = self:GetCurrentVirtualMapCZ() return C end
function Astrolabe:GetCurrentVirtualMapZone() local C, Z = self:GetCurrentVirtualMapCZ() return Z end

-- Does much the same as GetMapContinents, but returns as an array and includes the virtual continents in the mix
function Astrolabe:GetMapVirtualContinents()
  local rv = {GetMapContinents()}
  for k, v in pairs(VirtualContinentIndexes) do
    rv[v] = k .. "_Continent"
  end
  return rv
end

-- Does much the same as GetMapContinents, but returns as an array and includes the virtual continents in the mix
function Astrolabe:GetMapVirtualZones(zone)
  for k, v in pairs(VirtualContinentIndexes) do
    if v == zone then
      return {[1] = k}
    end
  end
  
  return {GetMapZones(zone)}
end

-- How many zones a continent's map has, counting any the game has no name for: GetMapZones gives those as nil, which
-- a client patch's maps can be (the WDM patch's caves and starting areas, where its area names aren't the ones loaded).
function Astrolabe:GetNumMapVirtualZones(zone)
  for k, v in pairs(VirtualContinentIndexes) do
    if v == zone then
      return 1
    end
  end
  
  return select("#", GetMapZones(zone))
end

function Astrolabe:GetMapTexture(c, z)
  for k, v in pairs(VirtualContinentIndexes) do
    if v == c and z == 0 then
      return k .. "_Continent"
    elseif v == c and z == 1 then
      return k
    end
  end
  
  SetMapZoom(c, z)
  return (GetMapInfo())
end

--------------------------------------------------------------------------------------------------------------
-- General Utility Functions
--------------------------------------------------------------------------------------------------------------

function Astrolabe:ComputeDistance( c1, z1, x1, y1, c2, z2, x2, y2 )
  QuestHelper: Assert(c1 and z1 and x1 and y1 and c2 and z2 and x2 and y2)
	--[[
	argcheck(c1, 2, "number");
	assert(3, c1 >= 0, "ComputeDistance: Illegal continent index to c1: "..c1);
	argcheck(z1, 3, "number", "nil");
	argcheck(x1, 4, "number");
	argcheck(y1, 5, "number");
	argcheck(c2, 6, "number");
	assert(3, c2 >= 0, "ComputeDistance: Illegal continent index to c2: "..c2);
	argcheck(z2, 7, "number", "nil");
	argcheck(x2, 8, "number");
	argcheck(y2, 9, "number");
	--]]
	
	z1 = z1 or 0;
	z2 = z2 or 0;
	
	local dist, xDelta, yDelta;
	if ( c1 == c2 and z1 == z2 ) then
		-- points in the same zone
		local zoneData = WorldMapSize[c1];
		if ( z1 ~= 0 ) then
			zoneData = zoneData[z1];
		end
		xDelta = (x2 - x1) * zoneData.width;
		yDelta = (y2 - y1) * zoneData.height;
	
	elseif ( c1 == c2 ) then
		-- points on the same continent
		local zoneData = WorldMapSize[c1];
		x1, y1 = getContPosition(zoneData, z1, x1, y1);
		x2, y2 = getContPosition(zoneData, z2, x2, y2);
		xDelta = (x2 - x1);
		yDelta = (y2 - y1);
	
	elseif ( c1 and c2 ) then
		local cont1 = WorldMapSize[c1];
		local cont2 = WorldMapSize[c2];
		if ( cont1.parentContinent == cont2.parentContinent ) then
			x1, y1 = getContPosition(cont1, z1, x1, y1);
			x2, y2 = getContPosition(cont2, z2, x2, y2);
			if ( c1 ~= cont1.parentContinent ) then
				x1 = x1 + cont1.xOffset;
				y1 = y1 + cont1.yOffset;
			end
			if ( c2 ~= cont2.parentContinent ) then
				x2 = x2 + cont2.xOffset;
				y2 = y2 + cont2.yOffset;
			end
			
			xDelta = x2 - x1;
			yDelta = y2 - y1;
		end
	
	end
	if ( xDelta and yDelta ) then
		dist = sqrt(xDelta*xDelta + yDelta*yDelta);
	end
	return dist, xDelta, yDelta;
end

function Astrolabe:TranslateWorldMapPosition( C, Z, xPos, yPos, nC, nZ )
	--[[
	argcheck(C, 2, "number");
	argcheck(Z, 3, "number", "nil");
	argcheck(xPos, 4, "number");
	argcheck(yPos, 5, "number");
	argcheck(nC, 6, "number");
	argcheck(nZ, 7, "number", "nil");
	--]]
	
	Z = Z or 0;
	nZ = nZ or 0;
	if ( nC < 0 and nC > -77 ) then
		return;
	end
	
	local zoneData;
	if ( C == nC and Z == nZ ) then
		return xPos, yPos;
	
	elseif ( C == nC ) then
		-- points on the same continent
		zoneData = WorldMapSize[C];
		xPos, yPos = getContPosition(zoneData, Z, xPos, yPos);
		if ( nZ ~= 0 ) then
			zoneData = WorldMapSize[C][nZ];
			xPos = xPos - zoneData.xOffset;
			yPos = yPos - zoneData.yOffset;
		end
	
	elseif ( C and nC ) and ( WorldMapSize[C].parentContinent == WorldMapSize[nC].parentContinent ) then
		-- different continents, same world
		zoneData = WorldMapSize[C];
		local parentContinent = zoneData.parentContinent;
		xPos, yPos = getContPosition(zoneData, Z, xPos, yPos);
    if not xPos or not yPos then return end -- there is no such zone. why are you asking me such silly things? you are a terrible person. leave me in my despair.
		if ( C ~= parentContinent ) then
			-- translate up to world map if we aren't there already
			xPos = xPos + zoneData.xOffset;
			yPos = yPos + zoneData.yOffset;
			zoneData = WorldMapSize[parentContinent];
		end
		if ( nC ~= parentContinent ) then
			-- translate down to the new continent
			zoneData = WorldMapSize[nC];
			xPos = xPos - zoneData.xOffset;
			yPos = yPos - zoneData.yOffset;
			if ( nZ ~= 0 ) then
				zoneData = zoneData[nZ];
				xPos = xPos - zoneData.xOffset;
				yPos = yPos - zoneData.yOffset;
			end
		end
	
	else
		return;
	end
	
	return (xPos / zoneData.width), (yPos / zoneData.height);
end

function Astrolabe:GetAbsoluteContinentPosition( C, Z, xPos, yPos )
  if C == -1 then -- We're in a battleground that doesn't have a virtual continent, we're just kind of fucked.
    return
  end
  
  assert(0, type(WorldMapSize[C].parentContinent) == "number")
  
  local x, y = Astrolabe:TranslateWorldMapPosition(C, Z, xPos, yPos, WorldMapSize[C].parentContinent, 0)
  if not x or not y then return end
  local zoneData = WorldMapSize[WorldMapSize[C].parentContinent]
  return WorldMapSize[C].parentContinent, (x * zoneData.width), (y * zoneData.height)
end

function Astrolabe:FromAbsoluteContinentPosition(C, xPos, yPos)
  return C, 0, xPos / WorldMapSize[C].width, yPos / WorldMapSize[C].height
end

function Astrolabe:GetZoneWidth(c, z)
  if z ~= 0 then
    return WorldMapSize[c][z].width
  else
    return WorldMapSize[c].width
  end
end

--*****************************************************************************
-- This function will do its utmost to retrieve some sort of valid position 
-- for the specified unit, including changing the current map zoom (if needed).  
-- Map Zoom is returned to its previous setting before this function returns.  
--*****************************************************************************
function Astrolabe:GetUnitPosition( unit, noMapChange )
	local x, y = GetPlayerMapPosition(unit);
	if ( x <= 0 and y <= 0 ) then
		if ( noMapChange ) then
			-- no valid position on the current map, and we aren't allowed
			-- to change map zoom, so return
			return;
		end
		local lastCont, lastZone = GetCurrentMapContinent(), GetCurrentMapZone();
		SetMapToCurrentZone();
		x, y = GetPlayerMapPosition(unit);
		if ( x <= 0 and y <= 0 ) then
			SetMapZoom(GetCurrentMapContinent());
			x, y = GetPlayerMapPosition(unit);
			if ( x <= 0 and y <= 0 ) then
				-- we are in an instance or otherwise off the continent map
				return;
			end
		end
		local C, Z = GetCurrentMapContinent(), GetCurrentMapZone();
		if ( C ~= lastCont or Z ~= lastZone ) then
			SetMapZoom(lastCont, lastZone); -- set map zoom back to what it was before
		end
		return C, Z, x, y;
	end
	return self:GetCurrentVirtualMapContinent(), self:GetCurrentVirtualMapZone(), x, y;
end

--*****************************************************************************
-- This function will do its utmost to retrieve some sort of valid position 
-- for the specified unit, including changing the current map zoom (if needed).  
-- However, if a monitored WorldMapFrame (See AstrolabeMapMonitor.lua) is 
-- visible, then will simply return nil if the current zoom does not provide 
-- a valid position for the player unit.  Map Zoom is returned to its previous 
-- setting before this function returns, if it was changed.  
--*****************************************************************************
function Astrolabe:GetCurrentPlayerPosition()
	local x, y = GetPlayerMapPosition("player");
	if ( x <= 0 and y <= 0 ) then
		if ( self.WorldMapVisible ) then
			-- we know there is a visible world map, so don't cause 
			-- WORLD_MAP_UPDATE events by changing map zoom
			return;
		end
		local lastCont, lastZone = GetCurrentMapContinent(), GetCurrentMapZone();
		SetMapToCurrentZone();
		x, y = GetPlayerMapPosition("player");
		if ( x <= 0 and y <= 0 ) then
			SetMapZoom(GetCurrentMapContinent());
			x, y = GetPlayerMapPosition("player");
			if ( x <= 0 and y <= 0 ) then
        -- we are in an instance or otherwise off the continent map
				return;
			end
		end
		local C, Z = GetCurrentMapContinent(), GetCurrentMapZone();
    
		if ( C ~= lastCont or Z ~= lastZone ) then
			SetMapZoom(lastCont, lastZone); --set map zoom back to what it was before
		end
		return C, Z, x, y;
	end
  
	return self:GetCurrentVirtualMapContinent(), self:GetCurrentVirtualMapZone(), x, y;
end


--------------------------------------------------------------------------------------------------------------
-- Working Table Cache System
--------------------------------------------------------------------------------------------------------------

local tableCache = {};
tableCache["__mode"] = "v";
setmetatable(tableCache, tableCache);

local function GetWorkingTable( icon )
	if ( tableCache[icon] ) then
		return tableCache[icon];
	else
		local T = {};
		tableCache[icon] = T;
		return T;
	end
end


--------------------------------------------------------------------------------------------------------------
-- Minimap Icon Placement
--------------------------------------------------------------------------------------------------------------

--*****************************************************************************
-- local variables specifically for use in this section
--*****************************************************************************
local minimapRotationEnabled = false;
local minimapShape = false;

local MinimapCompassTexture = MinimapCompassTexture;
local MinimapCompassRing = MiniMapCompassRing;
function Astrolabe:GetFacing()
  if MinimapCompassRing then  -- 3.1 hackery
    return MinimapCompassRing:GetFacing()
  else
    return -GetPlayerFacing()
  end
end
local minimapRotationOffset = -Astrolabe.GetFacing()

function Astrolabe:GetMapDiameter()
  local minimapZoom = Minimap:GetZoom()
  if ( Astrolabe.minimapOutside ) then
		return MinimapSize.outdoor[minimapZoom];
	else
		return MinimapSize.indoor[minimapZoom];
	end
end

local function placeIconOnMinimap( minimap, minimapZoom, mapWidth, mapHeight, icon, dist, xDist, yDist )
	local mapDiameter;
	if ( Astrolabe.minimapOutside ) then
		mapDiameter = MinimapSize.outdoor[minimapZoom];
	else
		mapDiameter = MinimapSize.indoor[minimapZoom];
	end
	local mapRadius = mapDiameter / 2;
	local xScale = mapDiameter / mapWidth;
	local yScale = mapDiameter / mapHeight;
	local iconDiameter = ((icon:GetWidth() / 2) + 3) * xScale;
	local iconOnEdge = nil;
	local isRound = true;
	
	if ( minimapRotationEnabled ) then
		local sinTheta = sin(minimapRotationOffset)
		local cosTheta = cos(minimapRotationOffset)
		--[[
		Math Note
		The math that is acutally going on in the next 3 lines is:
			local dx, dy = xDist, -yDist
			xDist = (dx * cosTheta) + (dy * sinTheta)
			yDist = -((-dx * sinTheta) + (dy * cosTheta))
		
		This is because the origin for map coordinates is the top left corner
		of the map, not the bottom left, and so we have to reverse the vertical 
		distance when doing the our rotation, and then reverse the result vertical 
		distance because this rotation formula gives us a result with the origin based 
		in the bottom left corner (of the (+, +) quadrant).  
		The actual code is a simplification of the above.  
		]]
		local dx, dy = xDist, yDist
		xDist = (dx * cosTheta) - (dy * sinTheta)
		yDist = (dx * sinTheta) + (dy * cosTheta)
	end
	
	if ( minimapShape and not (xDist == 0 or yDist == 0) ) then
		isRound = (xDist < 0) and 1 or 3;
		if ( yDist < 0 ) then
			isRound = minimapShape[isRound];
		else
			isRound = minimapShape[isRound + 1];
		end
	end
	
	-- for non-circular portions of the Minimap edge
	if not ( isRound ) then
		dist = max(abs(xDist), abs(yDist))
	end

	if ( (dist + iconDiameter) > mapRadius ) then
		-- position along the outside of the Minimap
		iconOnEdge = true;
		local factor = (mapRadius - iconDiameter) / dist;
		xDist = xDist * factor;
		yDist = yDist * factor;
	end
	
	if ( Astrolabe.IconsOnEdge[icon] ~= iconOnEdge ) then
		Astrolabe.IconsOnEdge[icon] = iconOnEdge;
		Astrolabe.IconsOnEdgeChanged = true;
	end
	
	icon:ClearAllPoints();
	icon:SetPoint("CENTER", minimap, "CENTER", xDist/xScale, -yDist/yScale);
end

function Astrolabe:PlaceIconOnMinimap( icon, continent, zone, xPos, yPos )
	-- check argument types
	argcheck(icon, 2, "table");
	assert(3, icon.SetPoint and icon.ClearAllPoints, "Usage Message");
	argcheck(continent, 3, "number");
	argcheck(zone, 4, "number", "nil");
	argcheck(xPos, 5, "number");
	argcheck(yPos, 6, "number");
	
	local lC, lZ, lx, ly = unpack(self.LastPlayerPosition);
	local dist, xDist, yDist = self:ComputeDistance(lC, lZ, lx, ly, continent, zone, xPos, yPos);
	if not ( dist ) then
		--icon's position has no meaningful position relative to the player's current location
		return -1;
	end
  
	local iconData = GetWorkingTable(icon);
	if ( self.MinimapIcons[icon] ) then
		self.MinimapIcons[icon] = nil;
	else
		self.MinimapIconCount = self.MinimapIconCount + 1
	end
	
	-- We know this icon's position is valid, so we need to make sure the icon placement 
	-- system is active.  We call this here so that if this is the first icon being added to 
	-- an empty buffer, the full recalc will not completely redo the work done by this function 
	-- because the icon has not yet actually been placed in the buffer.  
	self.processingFrame:Show()
	
	AddedOrUpdatedIcons[icon] = iconData
	iconData.continent = continent;
	iconData.zone = zone;
	iconData.xPos = xPos;
	iconData.yPos = yPos;
	iconData.dist = dist;
	iconData.xDist = xDist;
	iconData.yDist = yDist;
	
	minimapRotationEnabled = GetCVar("rotateMinimap") ~= "0"
	if ( minimapRotationEnabled ) then
		minimapRotationOffset = -Astrolabe.GetFacing()
	end
	
	-- check Minimap Shape
	minimapShape = GetMinimapShape and ValidMinimapShapes[GetMinimapShape()];
	
	-- place the icon on the Minimap and :Show() it
	local map = Minimap
	placeIconOnMinimap(map, map:GetZoom(), map:GetWidth(), map:GetHeight(), icon, dist, xDist, yDist);
	icon:Show()
	
	return 0;
end

function Astrolabe:RemoveIconFromMinimap( icon )
	if not ( self.MinimapIcons[icon] ) then
		return 1;
	end
	AddedOrUpdatedIcons[icon] = nil
	self.MinimapIcons[icon] = nil;
	self.IconsOnEdge[icon] = nil;
	icon:Hide();
	
	local MinimapIconCount = self.MinimapIconCount - 1
	if ( MinimapIconCount <= 0 ) then
		-- no icons left to manage
		self.processingFrame:Hide()
		MinimapIconCount = 0 -- because I'm paranoid
	end
	self.MinimapIconCount = MinimapIconCount
	
	return 0;
end

function Astrolabe:RemoveAllMinimapIcons()
	self:DumpNewIconsCache()
	local MinimapIcons = self.MinimapIcons;
	local IconsOnEdge = self.IconsOnEdge;
	for k, v in pairs(MinimapIcons) do
		MinimapIcons[k] = nil;
		IconsOnEdge[k] = nil;
		k:Hide();
	end
	self.MinimapIconCount = 0
	self.processingFrame:Hide()
end

local lastZoom; -- to remember the last seen Minimap zoom level

-- local variables to track the status of the two update coroutines
local fullUpdateInProgress = true
local resetIncrementalUpdate = false
local resetFullUpdate = false

-- Incremental Update Code
do
	-- local variables to track the incremental update coroutine
	local incrementalUpdateCrashed = true
	local incrementalUpdateThread
	
	local function UpdateMinimapIconPositions( self )
		yield()
		
		while ( true ) do
			self:DumpNewIconsCache() -- put new/updated icons into the main datacache
			
			resetIncrementalUpdate = false -- by definition, the incremental update is reset if it is here
			
			local C, Z, x, y = self:GetCurrentPlayerPosition();
			if ( C and C ~= -1 ) then
				local lastPosition = self.LastPlayerPosition;
				local lC, lZ, lx, ly = unpack(lastPosition);
				
				minimapRotationEnabled = GetCVar("rotateMinimap") ~= "0"
				if ( minimapRotationEnabled ) then
					minimapRotationOffset = -Astrolabe.GetFacing()
				end
				
				-- check current frame rate
				local numPerCycle = min(50, GetFramerate() * (self.MinimapUpdateMultiplier or 1))
				
				-- check Minimap Shape
				minimapShape = GetMinimapShape and ValidMinimapShapes[GetMinimapShape()];
				
				if ( lC == C and lZ == Z and lx == x and ly == y ) then
					-- player has not moved since the last update
					if ( lastZoom ~= Minimap:GetZoom() or self.ForceNextUpdate or minimapRotationEnabled ) then
						local currentZoom = Minimap:GetZoom();
						lastZoom = currentZoom;
						local mapWidth = Minimap:GetWidth();
						local mapHeight = Minimap:GetHeight();
						numPerCycle = numPerCycle * 2
						local count = 0
						for icon, data in pairs(self.MinimapIcons) do
							placeIconOnMinimap(Minimap, currentZoom, mapWidth, mapHeight, icon, data.dist, data.xDist, data.yDist);
							
							count = count + 1
							if ( count > numPerCycle ) then
								count = 0
								yield()
								-- check if the incremental update cycle needs to be reset 
								-- because a full update has been run
								if ( resetIncrementalUpdate ) then
									break;
								end
							end
						end
						self.ForceNextUpdate = false;
					end
				else
					local dist, xDelta, yDelta = self:ComputeDistance(lC, lZ, lx, ly, C, Z, x, y);
					if ( dist ) then
						local currentZoom = Minimap:GetZoom();
						lastZoom = currentZoom;
						local mapWidth = Minimap:GetWidth();
						local mapHeight = Minimap:GetHeight();
						local count = 0
						for icon, data in pairs(self.MinimapIcons) do
							local xDist = data.xDist - xDelta;
							local yDist = data.yDist - yDelta;
							local dist = sqrt(xDist*xDist + yDist*yDist);
							placeIconOnMinimap(Minimap, currentZoom, mapWidth, mapHeight, icon, dist, xDist, yDist);
							
							data.dist = dist;
							data.xDist = xDist;
							data.yDist = yDist;
							
							count = count + 1
							if ( count >= numPerCycle ) then
								count = 0
								yield()
								-- check if the incremental update cycle needs to be reset 
								-- because a full update has been run
								if ( resetIncrementalUpdate ) then
									break;
								end
							end
						end
						if not ( resetIncrementalUpdate ) then
							lastPosition[1] = C;
							lastPosition[2] = Z;
							lastPosition[3] = x;
							lastPosition[4] = y;
						end
					else
						self:RemoveAllMinimapIcons()
						lastPosition[1] = C;
						lastPosition[2] = Z;
						lastPosition[3] = x;
						lastPosition[4] = y;
					end
				end
			else
				if not ( self.WorldMapVisible ) then
					self.processingFrame:Hide();
				end
			end
			
			-- if we've been reset, then we want to start the new cycle immediately
			if not ( resetIncrementalUpdate ) then
				yield()
			end
		end
	end
	
	function Astrolabe:UpdateMinimapIconPositions()
		if ( fullUpdateInProgress ) then
			-- if we're in the middle a a full update, we want to finish that first
			self:CalculateMinimapIconPositions()
		else
			if ( incrementalUpdateCrashed ) then
				incrementalUpdateThread = coroutine.wrap(UpdateMinimapIconPositions)
				incrementalUpdateThread(self) --initialize the thread
			end
			incrementalUpdateCrashed = true
			incrementalUpdateThread()
			incrementalUpdateCrashed = false
		end
	end
end

-- Full Update Code
do
	-- local variables to track the full update coroutine
	local fullUpdateCrashed = true
	local fullUpdateThread
	
	local function CalculateMinimapIconPositions( self )
		yield()
		
		while ( true ) do
			self:DumpNewIconsCache() -- put new/updated icons into the main datacache
			
			resetFullUpdate = false -- by definition, the full update is reset if it is here
      
			fullUpdateInProgress = true -- set the flag the says a full update is in progress
			
			local C, Z, x, y = self:GetCurrentPlayerPosition();
			if ( C and C ~= -1 ) then
				minimapRotationEnabled = GetCVar("rotateMinimap") ~= "0"
				if ( minimapRotationEnabled ) then
					minimapRotationOffset = Astrolabe.GetFacing()
				end
				
				-- check current frame rate
				local numPerCycle = GetFramerate() * (self.MinimapUpdateMultiplier or 1) * 2
				
				-- check Minimap Shape
				minimapShape = GetMinimapShape and ValidMinimapShapes[GetMinimapShape()];
				
				local currentZoom = Minimap:GetZoom();
				lastZoom = currentZoom;
				local mapWidth = Minimap:GetWidth();
				local mapHeight = Minimap:GetHeight();
				local count = 0
				for icon, data in pairs(self.MinimapIcons) do
					local dist, xDist, yDist = self:ComputeDistance(C, Z, x, y, data.continent, data.zone, data.xPos, data.yPos);
					if ( dist ) then
						placeIconOnMinimap(Minimap, currentZoom, mapWidth, mapHeight, icon, dist, xDist, yDist);
						
						data.dist = dist;
						data.xDist = xDist;
						data.yDist = yDist;
					else
						self:RemoveIconFromMinimap(icon)
					end
					
					count = count + 1
					if ( count >= numPerCycle ) then
						count = 0
						yield()
						-- check if we need to restart due to the full update being reset
						if ( resetFullUpdate ) then
							break;
						end
					end
				end
				
				if not ( resetFullUpdate ) then
					local lastPosition = self.LastPlayerPosition;
					lastPosition[1] = C;
					lastPosition[2] = Z;
					lastPosition[3] = x;
					lastPosition[4] = y;
					
					resetIncrementalUpdate = true
				end
			else
				if not ( self.WorldMapVisible ) then
					self.processingFrame:Hide();
				end
			end
			
			-- if we've been reset, then we want to start the new cycle immediately
			if not ( resetFullUpdate ) then
				fullUpdateInProgress = false
				yield()
			end
		end
	end
	
	function Astrolabe:CalculateMinimapIconPositions( reset )
		if ( fullUpdateCrashed ) then
			fullUpdateThread = coroutine.wrap(CalculateMinimapIconPositions)
			fullUpdateThread(self) --initialize the thread
		elseif ( reset ) then
			resetFullUpdate = true
		end
		fullUpdateCrashed = true
		fullUpdateThread()
		fullUpdateCrashed = false
		
		-- return result flag
		if ( fullUpdateInProgress ) then
			return 1 -- full update started, but did not complete on this cycle
		
		else
			if ( resetIncrementalUpdate ) then
				return 0 -- update completed
			else
				return -1 -- full update did no occur for some reason
			end
		
		end
	end
end

function Astrolabe:GetDistanceToIcon( icon )
	local data = self.MinimapIcons[icon];
	if ( data ) then
		return data.dist, data.xDist, data.yDist;
	end
end

function Astrolabe:IsIconOnEdge( icon )
	return self.IconsOnEdge[icon];
end

function Astrolabe:GetDirectionToIcon( icon )
	local data = self.MinimapIcons[icon];
	if ( data ) then
		local dir = atan2(data.xDist, -(data.yDist))
		if ( dir > 0 ) then
			return twoPi - dir;
		else
			return -dir;
		end
	end
end

function Astrolabe:Register_OnEdgeChanged_Callback( func, ident )
	-- check argument types
	argcheck(func, 2, "function");
	
	self.IconsOnEdge_GroupChangeCallbacks[func] = ident;
end

--*****************************************************************************
-- INTERNAL USE ONLY PLEASE!!!
-- Calling this function at the wrong time can cause errors
--*****************************************************************************
function Astrolabe:DumpNewIconsCache()
	local MinimapIcons = self.MinimapIcons
	for icon, data in pairs(AddedOrUpdatedIcons) do
		MinimapIcons[icon] = data
		AddedOrUpdatedIcons[icon] = nil
	end
	-- we now need to restart any updates that were in progress
	resetIncrementalUpdate = true
	resetFullUpdate = true
end


--------------------------------------------------------------------------------------------------------------
-- World Map Icon Placement
--------------------------------------------------------------------------------------------------------------

function Astrolabe:PlaceIconOnWorldMap( worldMapFrame, icon, continent, zone, xPos, yPos )
	-- check argument types
	argcheck(worldMapFrame, 2, "table");
	assert(3, worldMapFrame.GetWidth and worldMapFrame.GetHeight, "Usage Message");
	argcheck(icon, 3, "table");
	assert(3, icon.SetPoint and icon.ClearAllPoints, "Usage Message");
	argcheck(continent, 4, "number");
	argcheck(zone, 5, "number", "nil");
	argcheck(xPos, 6, "number");
	argcheck(yPos, 7, "number");
	
	local C, Z = self:GetCurrentVirtualMapCZ();
	local nX, nY = self:TranslateWorldMapPosition(continent, zone, xPos, yPos, C, Z);
	
	-- anchor and :Show() the icon if it is within the boundry of the current map, :Hide() it otherwise
	if ( nX and nY and (0 < nX and nX <= 1) and (0 < nY and nY <= 1) ) then
		icon:ClearAllPoints();
		icon:SetPoint("CENTER", worldMapFrame, "TOPLEFT", nX * worldMapFrame:GetWidth(), -nY * worldMapFrame:GetHeight());
		icon:Show();
	else
		icon:Hide();
	end
	return nX, nY;
end


--------------------------------------------------------------------------------------------------------------
-- Handler Scripts
--------------------------------------------------------------------------------------------------------------

function Astrolabe:OnEvent( frame, event )
	if ( event == "MINIMAP_UPDATE_ZOOM" ) then
		-- update minimap zoom scale
		local curZoom = Minimap:GetZoom();
		if ( GetCVar("minimapZoom") == GetCVar("minimapInsideZoom") ) then
			if ( curZoom < 2 ) then
				Minimap:SetZoom(curZoom + 1);
			else
				Minimap:SetZoom(curZoom - 1);
			end
		end
		if ( GetCVar("minimapZoom")+0 == Minimap:GetZoom() ) then
			self.minimapOutside = true;
		else
			self.minimapOutside = false;
		end
		Minimap:SetZoom(curZoom);
		
		-- re-calculate all Minimap Icon positions
		if ( frame:IsVisible() ) then
			self:CalculateMinimapIconPositions(true);
		end
	
	elseif ( event == "PLAYER_LEAVING_WORLD" ) then
		frame:Hide(); -- yes, I know this is redunant
		self:RemoveAllMinimapIcons(); --dump all minimap icons
	
	elseif ( event == "PLAYER_ENTERING_WORLD" ) then
		frame:Show();
		if not ( frame:IsVisible() ) then
			-- do the minimap recalculation anyways if the OnShow script didn't execute
			-- this is done to ensure the accuracy of information about icons that were 
			-- inserted while the Player was in the process of zoning
			self:CalculateMinimapIconPositions(true);
		end
	
	elseif ( event == "ZONE_CHANGED_NEW_AREA" ) then
		frame:Hide();
		frame:Show();
	
	end
end

function Astrolabe:OnUpdate( frame, elapsed )
	-- on-edge group changed call-backs
	if ( self.IconsOnEdgeChanged ) then
		self.IconsOnEdgeChanged = false;
		for func in pairs(self.IconsOnEdge_GroupChangeCallbacks) do
			pcall(func);
		end
	end
	
	self:UpdateMinimapIconPositions();
end

function Astrolabe:OnShow( frame )
	-- set the world map to a zoom with a valid player position
	if not ( self.WorldMapVisible ) then
		SetMapToCurrentZone();
	end
	local C, Z = Astrolabe:GetCurrentPlayerPosition();
	if ( C and C ~= -1 ) then
		if C >= 0 then  -- If we're in Wackyland, we can't change the world map anyway, so at least it's probably right
			SetMapZoom(C, Z);
		end
	else
		frame:Hide();
		return
	end
	
	-- re-calculate minimap icon positions
	self:CalculateMinimapIconPositions(true);
	
	if ( self.MinimapIconCount <= 0 ) then
		-- no icons left to manage
		self.processingFrame:Hide()
	end
end

-- called by AstrolabMapMonitor when all world maps are hidden
function Astrolabe:AllWorldMapsHidden()
	if ( IsLoggedIn() ) then
		self.processingFrame:Hide();
		self.processingFrame:Show();
	end
end

function Astrolabe:SetMinimapObject(minimap)
	Minimap = minimap
	self:UpdateMinimapIconPositions()
end
function Astrolabe:GetMinimapObject()
  return Minimap
end

--------------------------------------------------------------------------------------------------------------
-- Library Registration
--------------------------------------------------------------------------------------------------------------

local function activate( newInstance, oldInstance )
	if ( oldInstance ) then -- this is an upgrade activate
		if ( oldInstance.DumpNewIconsCache ) then
			oldInstance:DumpNewIconsCache()
		end
		for k, v in pairs(oldInstance) do
			if ( type(v) ~= "function" and (not configConstants[k]) ) then
				newInstance[k] = v;
			end
		end
		-- sync up the current MinimapIconCount value
		local iconCount = 0
		for _ in pairs(newInstance.MinimapIcons) do
			iconCount = iconCount + 1
		end
		newInstance.MinimapIconCount = iconCount
		
		Astrolabe = oldInstance;
	else
		local frame = CreateFrame("Frame");
		newInstance.processingFrame = frame;
		
		newInstance.ContinentList = Astrolabe:GetMapVirtualContinents();
    
		-- Every zone of each continent by its map's name, as the game lists them. Only those before the first zone
		-- without a name used to be: a client patch's maps without names (WDM's caves) left the zones after them under
		-- the names shown for them, which match none of the zone data below, so nothing could be placed in them.
		for C in pairs(newInstance.ContinentList) do
			local zones = Astrolabe:GetMapVirtualZones(C);
			newInstance.ContinentList[C] = zones;
			for Z = 1, Astrolabe:GetNumMapVirtualZones(C) do
				zones[Z] = Astrolabe:GetMapTexture(C, Z);
			end
		end
	end
	configConstants = nil -- we don't need this anymore
	
	local frame = newInstance.processingFrame;
	frame:Hide();
	frame:SetParent("Minimap");
	frame:UnregisterAllEvents();
	frame:RegisterEvent("MINIMAP_UPDATE_ZOOM");
	frame:RegisterEvent("PLAYER_LEAVING_WORLD");
	frame:RegisterEvent("PLAYER_ENTERING_WORLD");
	frame:RegisterEvent("ZONE_CHANGED_NEW_AREA");
	frame:SetScript("OnEvent",
		function( frame, event, ... )
			Astrolabe:OnEvent(frame, event, ...);
		end
	);
	frame:SetScript("OnUpdate",
		function( frame, elapsed )
			Astrolabe:OnUpdate(frame, elapsed);
		end
	);
	frame:SetScript("OnShow",
		function( frame )
			Astrolabe:OnShow(frame);
		end
	);
	
	setmetatable(Astrolabe.MinimapIcons, MinimapIconsMetatable)
end

--------------------------------------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------------------------------------

-- diameter of the Minimap in game yards at
-- the various possible zoom levels
MinimapSize = {
	indoor = {
		[0] = 300, -- scale
		[1] = 240, -- 1.25
		[2] = 180, -- 5/3
		[3] = 120, -- 2.5
		[4] = 80,  -- 3.75
		[5] = 50,  -- 6
	},
	outdoor = {
		[0] = 466 + 2/3, -- scale
		[1] = 400,       -- 7/6
		[2] = 333 + 1/3, -- 1.4
		[3] = 266 + 2/6, -- 1.75
		[4] = 200,       -- 7/3
		[5] = 133 + 1/3, -- 3.5
	},
}

ValidMinimapShapes = {
	-- { upper-left, lower-left, upper-right, lower-right }
	["SQUARE"]                = { false, false, false, false },
	["CORNER-TOPLEFT"]        = { true,  false, false, false },
	["CORNER-TOPRIGHT"]       = { false, false, true,  false },
	["CORNER-BOTTOMLEFT"]     = { false, true,  false, false },
	["CORNER-BOTTOMRIGHT"]    = { false, false, false, true },
	["SIDE-LEFT"]             = { true,  true,  false, false },
	["SIDE-RIGHT"]            = { false, false, true,  true },
	["SIDE-TOP"]              = { true,  false, true,  false },
	["SIDE-BOTTOM"]           = { false, true,  false, true },
	["TRICORNER-TOPLEFT"]     = { true,  true,  true,  false },
	["TRICORNER-TOPRIGHT"]    = { true,  false, true,  true },
	["TRICORNER-BOTTOMLEFT"]  = { true,  true,  false, true },
	["TRICORNER-BOTTOMRIGHT"] = { false, true,  true,  true },
}

-- distances across and offsets of the world maps
-- in game yards
WorldMapSize = {
	-- World Map of Azeroth
	[0] = {
		parentContinent = 0,
		height = 29688.932932224,
		width = 44537.340058402,
	},
	-- Kalimdor
	{ -- [1]
		parentContinent = 0,
		height = 24533.025279205,
		width = 36800.210572494,
		xOffset = -8311.793923510446,
		yOffset = 1815.215685280706,
		zoneData = {
			Ashenvale = {
				height = 3843.722811451077,
				width = 5766.728884700476,
				xOffset = 15366.76755576002,
				yOffset = 8126.925260781192,
        mapID = 331,
			},
			Aszhara = {
				height = 3381.225696279877,
				width = 5070.888165752819,
				xOffset = 20343.90485013144,
				yOffset = 7458.180046130774,
        mapID = 16,
			},
			AzuremystIsle = {
				height = 2714.561862167815,
				width = 4070.883253576282,
				xOffset = 9966.70736478994,
				yOffset = 5460.278138661794,
        mapID = 3524,
			},
			Barrens = {
				height = 6756.202067150937,
				width = 10133.44343943073,
				xOffset = 14443.84117394525,
				yOffset = 11187.32013604393,
        mapID = 17,
			},
			BloodmystIsle = {
				height = 2174.984710698752,
				width = 3262.517428121028,
				xOffset = 9541.713418184554,
				yOffset = 3424.874558234072,
        mapID = 3525,
			},
			Darkshore = {
				height = 4366.636219106706,
				width = 6550.06962983463,
				xOffset = 14125.08809600818,
				yOffset = 4466.534412478246,
        mapID = 148,
			},
			Darnassis = {
				height = 705.7248633938184,
				width = 1058.342927027606,
				xOffset = 14128.39258617903,
				yOffset = 2561.565012455802,
        mapID = 1657,
			},
			Desolace = {
				height = 2997.895174253872,
				width = 4495.882023201739,
				xOffset = 12833.40729836031,
				yOffset = 12347.72848626745,
        mapID = 405,
			},
			Durotar = {
				height = 3524.975114832228,
				width = 5287.558038649864,
				xOffset = 19029.30699887344,
				yOffset = 10991.48801260963,
        mapID = 14,
			},
			Dustwallow = {
				height = 3499.975146240067,
				width = 5250.057259791282,
				xOffset = 18041.79657043901,
				yOffset = 14833.12751666842,
        mapID = 15,
			},
			Felwood = {
				height = 3833.305958270781,
				width = 5750.062034325837,
				xOffset = 15425.10163773161,
				yOffset = 5666.526367166872,
        mapID = 361,
			},
			Feralas = {
				height = 4633.30011661694,
				width = 6950.075260353015,
				xOffset = 11625.06045254075,
				yOffset = 15166.45834829251,
        mapID = 357,
			},
			Moonglade = {
				height = 1539.572509508711,
				width = 2308.356845256911,
				xOffset = 18448.05172159372,
				yOffset = 4308.20254319874,
        mapID = 493,
			},
			Mulgore = {
				height = 3424.975945100366,
				width = 5137.555355060729,
				xOffset = 15018.84750987729,
				yOffset = 13072.72336630089,
        mapID = 215,
			},
			Ogrimmar = {
				height = 935.4100697456119,
				width = 1402.621211455915,
				xOffset = 20747.42666130799,
				yOffset = 10525.94769396873,
        mapID = 1637,
			},
			Silithus = {
				height = 2322.899061688691,
				width = 3483.371975265956,
				xOffset = 14529.25864164056,
				yOffset = 18758.10068625832,
        mapID = 1377,
			},
			StonetalonMountains = {
				height = 3256.226691571251,
				width = 4883.385977951072,
				xOffset = 13820.91773479217,
				yOffset = 9883.162892509636,
        mapID = 406,
			},
			Tanaris = {
				height = 4599.965662459992,
				width = 6900.073766103516,
				xOffset = 17285.539010128,
				yOffset = 18674.7673661939,
        mapID = 440,
			},
			Teldrassil = {
				height = 3393.726923234355,
				width = 5091.720903621394,
				xOffset = 13252.16205313556,
				yOffset = 968.6418744503761,
        mapID = 141,
			},
			TheExodar = {
				height = 704.6826864472878,
				width = 1056.781131437323,
				xOffset = 10533.08314172693,
				yOffset = 6276.205331713322,
        mapID = 3557,
			},
			ThousandNeedles = {
				height = 2933.312180524323,
				width = 4400.046681282484,
				xOffset = 17500.12437633161,
				yOffset = 16766.44698282704,
        mapID = 400,
			},
			ThunderBluff = {
				height = 695.8282721105132,
				width = 1043.761263579803,
				xOffset = 16550.11410485969,
				yOffset = 13649.80260929285,
        mapID = 1638,
			},
			UngoroCrater = {
				height = 2466.647220780505,
				width = 3700.040077455555,
				xOffset = 16533.44712326324,
				yOffset = 18766.4334494793,
        mapID = 490,
			},
			Winterspring = {
				height = 4733.299561046713,
				width = 7100.077599808275,
				xOffset = 17383.45606038691,
				yOffset = 4266.536453420381,
        mapID = 618,
			},
		},
	},
	-- Eastern Kingdoms
	{ -- [2]
		parentContinent = 0,
		height = 27149.795290881,
		width = 40741.175327834,
		xOffset = 14407.1086092051,
		yOffset = 290.3230897653046,
		zoneData = {
			Alterac = {
				height = 1866.673586850316,
				width = 2800.000436369314,
				xOffset = 17388.63313899802,
				yOffset = 9676.382605411302,
        mapID = 2597,
			},
			Arathi = {
				height = 2400.0092446309,
				width = 3599.999380663208,
				xOffset = 19038.63328411639,
				yOffset = 11309.72201070757,
        mapID = 3358,
			},
			Badlands = {
				height = 1658.340965090961,
				width = 2487.498490907989,
				xOffset = 20251.1337564772,
				yOffset = 17065.99404487956,
        mapID = 3,
			},
			BlastedLands = {
				height = 2233.343415116865,
				width = 3349.999381676505,
				xOffset = 19413.63362865575,
				yOffset = 21743.09582955139,
        mapID = 4,
			},
			BurningSteppes = {
				height = 1952.091972408385,
				width = 2929.16694293186,
				xOffset = 18438.633261567,
				yOffset = 18207.66513379744,
        mapID = 46,
			},
			DeadwindPass = {
				height = 1666.673818905317,
				width = 2499.999888210889,
				xOffset = 19005.29993968603,
				yOffset = 21043.0932328648,
        mapID = 41,
			},
			DunMorogh = {
				height = 3283.345779814337,
				width = 4924.998791911572,
				xOffset = 16369.8840376619,
				yOffset = 15053.48695195484,
        mapID = 1,
			},
			Duskwood = {
				height = 1800.007653419076,
				width = 2699.999669551933,
				xOffset = 17338.63354148773,
				yOffset = 20893.09259181909,
        mapID = 10,
			},
			EasternPlaguelands = {
        height = 2687.510360231216,
        width = 4031.249051993366,
        xOffset = 20459.46801235962,
        yOffset = 7472.207045901617,
        mapID = 139,
			},
			Elwynn = {
				height = 2314.591970284716,
				width = 3470.831971412848,
				xOffset = 16636.55099386465,
				yOffset = 19116.0027890283,
        mapID = 12,
			},
			EversongWoods = {
				height = 3283.346366715794,
				width = 4924.998483501337,
				xOffset = 20259.46725884782,
				yOffset = 2534.687567863296,
        mapID = 3430,
			},
			Ghostlands = {
				height = 2200.008945183733,
				width = 3300.002855743766,
				xOffset = 21055.29786070095,
				yOffset = 5309.698546426793,
        mapID = 3433,
			},
			Hilsbrad = {
				height = 2133.341840477916,
				width = 3200.000391416799,
				xOffset = 17105.29968281043,
				yOffset = 10776.38652289269,
        mapID = 267,
			},
			Hinterlands = {
				height = 2566.676323518885,
				width = 3849.998492380244,
				xOffset = 19746.96704279287,
				yOffset = 9709.715966757984,
        mapID = 47,
			},
			Ironforge = {
				height = 527.6056771582851,
				width = 790.6252518322632,
				xOffset = 18885.55815177769,
				yOffset = 15745.64795436116,
        mapID = 1537,
			},
			LochModan = {
				height = 1839.590356444166,
				width = 2758.33360594204,
				xOffset = 20165.71623436714,
				yOffset = 15663.90573348468,
        mapID = 38,
			},
			Redridge = {
				height = 1447.922213393415,
				width = 2170.833229570681,
				xOffset = 19742.79960560691,
				yOffset = 19751.42209395218,
        mapID = 44,
			},
			SearingGorge = {
				height = 1487.505203229038,
				width = 2231.250200533406,
				xOffset = 18494.88325409831,
				yOffset = 17276.41231120941,
        mapID = 51,
			},
			SilvermoonCity = {
				height = 806.7751969249011,
				width = 1211.458551923779,
				xOffset = 22172.71573747824,
				yOffset = 3422.647395021269,
        mapID = 3487,
			},
			Silverpine = {
				height = 2800.011187621704,
				width = 4200.000573479695,
				xOffset = 14721.96646274185,
				yOffset = 9509.714741967448,
        mapID = 130,
			},
			Stormwind = {
        height = 1158.33686894901,
        width = 1737.498058940429,
        xOffset = 16449.05164642256,
        yOffset = 19172.25350774846,
        mapID = 1519,
			},
			Stranglethorn = {
				height = 4254.18312444072,
				width = 6381.248484543122,
				xOffset = 15951.13375783437,
				yOffset = 22345.18258706305,
        mapID = 33,
			},
			Sunwell = {
				height = 2218.756638064149,
				width = 3327.084777999942,
				xOffset = 21074.0484502027,
				yOffset = 7.595267688679496,
        mapID = 4080,
			},
			SwampOfSorrows = {
				height = 1529.173695058727,
				width = 2293.753807610138,
				xOffset = 20394.88183258176,
				yOffset = 20797.25913588854,
        mapID = 8,
			},
			Tirisfal = {
				height = 3012.510490816506,
				width = 4518.749381850256,
				xOffset = 15138.63417865412,
				yOffset = 7338.874503644808,
        mapID = 85,
			},
			Undercity = {
				height = 640.1067253394195,
				width = 959.3752013853186,
				xOffset = 17298.77399735696,
				yOffset = 9298.435338905521,
        mapID = 1497,
			},
			WesternPlaguelands = {
				height = 2866.677213191588,
				width = 4299.998717025251,
				xOffset = 17755.30067544475,
				yOffset = 7809.708745090687,
        mapID = 28,
			},
			Westfall = {
				height = 2333.342039971409,
				width = 3500.001170481545,
				xOffset = 15155.29922254704,
				yOffset = 20576.42557120998,
        mapID = 40,
			},
			Wetlands = {
				height = 2756.260286844545,
				width = 4135.414389381328,
				xOffset = 18561.55091405621,
				yOffset = 13324.31339403164,
        mapID = 11,
			},
		},
	},
	-- Outland
	{ -- [3]
		parentContinent = 3,
		height = 11642.355227091,
		width = 17463.987300595,
		zoneData = {
			BladesEdgeMountains = {
				height = 3616.553511321226,
				width = 5424.972055480694,
				xOffset = 4150.184214583454,
				yOffset = 1412.98225932006,
        mapID = 3522,
			},
			Hellfire = {
				height = 3443.642450656037,
				width = 5164.556104714847,
				xOffset = 7456.417230912641,
				yOffset = 4339.973750274888,
        mapID = 3483,
			},
			Nagrand = {
				height = 3683.218538167106,
				width = 5524.971495006054,
				xOffset = 2700.192018521809,
				yOffset = 5779.511974812862,
        mapID = 3518,
			},
			Netherstorm = {
				height = 3716.550608724641,
				width = 5574.970083688359,
				xOffset = 7512.667416095402,
				yOffset = 365.0979827402549,
        mapID = 3523,
			},
			ShadowmoonValley = {
				height = 3666.552070430093,
				width = 5499.971770418525,
				xOffset = 8770.993458280615,
				yOffset = 7769.033264592288,
        mapID = 3520,
			},
			ShattrathCity = {
				height = 870.8059516186869,
				width = 1306.242821388422,
				xOffset = 6860.744740098593,
				yOffset = 7295.086120456203,
        mapID = 3703,
			},
			TerokkarForest = {
				height = 3599.887783533737,
				width = 5399.971351016305,
				xOffset = 5912.675516998205,
				yOffset = 6821.146319031154,
        mapID = 3519,
			},
			Zangarmarsh = {
				height = 3351.978710181591,
				width = 5027.057650868489,
				xOffset = 3521.020638264577,
				yOffset = 3885.821278366336,
        mapID = 3521,
			},
		},
	},
}

--- WotLK Adjustments, now permanently enabled. Someday I should probably merge these in.
if true then
	WorldMapSize[0].height = 31809.64859753034;
	WorldMapSize[0].width = 47714.27770954026;
	
	WorldMapSize[1].xOffset = -8590.409362625034;
	WorldMapSize[1].yOffset = 5628.694276155668;
	
	WorldMapSize[2].xOffset = 18542.31268111796;
	WorldMapSize[2].yOffset = 3585.574682467752;

	
	WorldMapSize[4] = {
		parentContinent = 0,
		height = 11834.31067391958,
		width = 17751.3936186856,
		xOffset = 16020.94093549576,
		yOffset = 454.2464807713226,
		zoneData = {
			BoreanTundra = {
				height = 3843.765503862232,
				width = 5764.58206497758,
				xOffset = 646.3186767730767,
				yOffset = 5695.480016983896,
        mapID = 3537,
			},
			CrystalsongForest = {
				height = 1814.590053385046,
				width = 2722.916164555434,
				xOffset = 7773.400227973558,
				yOffset = 4091.307437548815,
        mapID = 2817,
			},
			Dalaran = {
				height = 553.3419356683534,
				width = 830.014625253355,
				xOffset = 8164.640128758279,
				yOffset = 4526.722218200071,
        mapID = 4395,
			},
			Dragonblight = {
				height = 3739.597759999098,
				width = 5608.331259502691,
				xOffset = 5590.067753073641,
				yOffset = 5018.394106536425,
        mapID = 65,
			},
			GrizzlyHills = {
				height = 3500.013349296343,
				width = 5249.9986179934,
				xOffset = 10327.56614428777,
				yOffset = 5076.727864214266,
        mapID = 394,
			},
			HowlingFjord = {
				height = 4031.266275060274,
				width = 6045.831339550668,
				xOffset = 10615.0658552538,
				yOffset = 7476.736868262738,
        mapID = 495,
			},
			IcecrownGlacier = {
				height = 4181.266519840844,
				width = 6270.832975322177,
				xOffset = 3773.401695036191,
				yOffset = 1166.296622984233,
        mapID = 210,
			},
			LakeWintergrasp = {
				height = 1983.342901980711,
				width = 2974.999377667768,
				xOffset = 4887.984320612982,
				yOffset = 4876.725348039468,
        mapID = 4197,
			},
			SholazarBasin = {
				height = 2904.177559586215,
				width = 4356.248328680455,
				xOffset = 2287.985279107324,
				yOffset = 3305.887993444818,
        mapID = 3711,
			},
			TheStormPeaks = {
				height = 4741.684940421732,
				width = 7112.498205872217,
				xOffset = 7375.483315518691,
				yOffset = 395.4596828327046,
        mapID = 67,
			},
			ZulDrak = {
				height = 3329.179510740043,
				width = 4993.747919923504,
				xOffset = 9817.150055203074,
				yOffset = 2924.636381254688,
        mapID = 66,
			},
      HrothgarsLanding = {
        height = 2452.7,
        width = 2452.7*1.5,
        xOffset = 23967.599 - 17549.182,
        yOffset = 1027.392 - 1215.431,
      }
		},
	}
  
  local function VContinent(index, name, size)
    assert(1, not WorldMapSize[index], "denied")
    
    WorldMapSize[index] = {
      parentContinent = index,
      height = size,
      width = size*1.5,
      zoneData = { },
    }
    WorldMapSize[index].zoneData[name] = {
      height = size,
      width = size*1.5,
      xOffset = 0,
      yOffset = 0,
    }
  end
  
  VContinent(-77, "ScarletEnclave", 2125)
  
  
  VContinent(-80, "UtgardeKeep1", 100) -- temporary value
  VContinent(-81, "UtgardeKeep2", 100) -- temporary value
  VContinent(-82, "UtgardeKeep3", 100) -- temporary value
  
  VContinent(-83, "TheNexus", 734.2)
  
  VContinent(-84, "AzjolNerub1", 100) -- temporary value
  VContinent(-85, "AzjolNerub2", 100) -- temporary value
  VContinent(-86, "AzjolNerub3", 100) -- temporary value
  
  VContinent(-87, "Ahnkahet", 648.3)
  
  VContinent(-88, "DrakTharonKeep1", 100) -- temporary value
  VContinent(-89, "DrakTharonKeep2", 100) -- temporary value
  
  VContinent(-90, "VioletHold", 170.83)
  
  VContinent(-91, "Gundrak", 603.35)
  
  VContinent(-92, "Ulduar77", 613.5) -- Halls of Stone
  
  VContinent(-93, "HallsofLightning1", 100) -- temporary value
  VContinent(-94, "HallsofLightning2", 100) -- temporary value
  
  VContinent(-95, "Nexus801", 100) -- temporary value -- Oculus
  VContinent(-96, "Nexus802", 100) -- temporary value
  VContinent(-97, "Nexus803", 100) -- temporary value
  VContinent(-98, "Nexus804", 100) -- temporary value
  
  VContinent(-99, "CoTStratholme1", 750.2)
  VContinent(-100, "CoTStratholme2", 1216.66)
  
  VContinent(-101, "UtgardePinnacle1", 100) -- temporary value  -- hey they spelled it right
  VContinent(-102, "UtgardePinnacle2", 100) -- temporary value
  
  VContinent(-103, "VaultofArchavon", 603.25) -- temporary value -- Weirdly, Emalon is actually within the "Vault of Archavon"
  
  VContinent(-104, "Naxxramas1", 1237.5) -- construct quarter
  VContinent(-105, "Naxxramas2", 1237.5) -- arachnid quarter
  VContinent(-106, "Naxxramas3", 1237.5) -- military quarter
  VContinent(-107, "Naxxramas4", 1237.5) -- plague quarter
  VContinent(-108, "Naxxramas5", 1379.9) -- overview
  VContinent(-109, "Naxxramas6", 437.3) -- lair
  
  VContinent(-110, "TheObsidianSanctum", 775.1)
  
  VContinent(-111, "TheEyeOfEternity", 286.7)
  
  VContinent(-112, "Ulduar", 2191.7) -- temporary value
  VContinent(-113, "Ulduar1", 446.5) -- temporary value
  VContinent(-114, "Ulduar2", 885.6) -- temporary value
  VContinent(-115, "Ulduar3", 100) -- temporary value
  VContinent(-116, "Ulduar4", 100) -- temporary value
  
  VContinent(-117, "TheForgeofSouls", 965.4) -- temporary value
  VContinent(-118, "PitofSaron", 1022.3)
end

VirtualContinentIndexes = { -- Don't change values here, since programs might want to store them
  ["ScarletEnclave"] = -77,
  
  ["UtgardeKeep1"] = -80,
  ["UtgardeKeep2"] = -81,
  ["UtgardeKeep3"] = -82,
  
  ["TheNexus"] = -83,
  
  ["AzjolNerub1"] = -84,
  ["AzjolNerub2"] = -85,
  ["AzjolNerub3"] = -86,
  
  ["Ahnkahet"] = -87,
  
  ["DrakTharonKeep1"] = -88,
  ["DrakTharonKeep2"] = -89,
  
  ["VioletHold"] = -90,
  
  ["Gundrak"] = -91,
  
  ["Ulduar77"] = -92, -- Halls of Stone
  
  ["HallsofLightning1"] = -93,
  ["HallsofLightning2"] = -94,
  
  ["Nexus801"] = -95, -- Oculus
  ["Nexus802"] = -96,
  ["Nexus803"] = -97,
  ["Nexus804"] = -98,
  
  ["CoTStratholme1"] = -99,
  ["CoTStratholme2"] = -100,
  
  ["UtgardePinnacle1"] = -101,  -- hey they spelled it right
  ["UtgardePinnacle2"] = -102,
  
  ["VaultofArchavon"] = -103, -- Weirdly, Emalon is actually within the "Vault of Archavon"
  
  ["Naxxramas1"] = -104,
  ["Naxxramas2"] = -105,
  ["Naxxramas3"] = -106,
  ["Naxxramas4"] = -107,
  ["Naxxramas5"] = -108,
  ["Naxxramas6"] = -109,
  
  ["TheObsidianSanctum"] = -110,
  
  ["TheEyeOfEternity"] = -111,
  
  ["Ulduar"] = -112,
  ["Ulduar1"] = -113,
  ["Ulduar2"] = -114,
  ["Ulduar3"] = -115,
  ["Ulduar4"] = -116,
  
  ["TheForgeofSouls"] = -117,
  ["PitofSaron"] = -118,
}

DongleStub:Register(Astrolabe, activate)

-- The maps a client patch adds to the zone lists of Kalimdor and the Eastern Kingdoms, for those who run one: the WDM
-- patch's caves, mines, dungeon entrances and starting areas, Hyjal and GM Island. Their sizes and places are worked
-- out from the patch's WorldMapArea.dbc as the game's own zones' above are from the game's (each continent's left and
-- top edges less the map's), so a position on one of them lands where it is. A client without the patch never lists
-- them, and they go unused.
local PatchMaps = {
  [1] = { -- Kalimdor
    Hyjal = { width = 3195.891, height = 2129.073, xOffset = 18205.753, yOffset = 6713.928, mapID = 616 }, -- Hyjal
    GMIsland = { width = 828.000, height = 541.000, xOffset = 318.775, yOffset = -3725.176, mapID = 876 }, -- GM Island
    ShadowglenStart = { width = 1450.001, height = 966.667, xOffset = 15575.108, yOffset = 1766.491, mapID = 6450 }, -- Shadowglen
    ValleyofTrialsStart = { width = 1350.000, height = 900.000, xOffset = 20708.441, yOffset = 12799.824, mapID = 6451 }, -- Valley of Trials
    CampNaracheStart = { width = 1766.668, height = 1177.082, xOffset = 16833.441, yOffset = 15376.908, mapID = 6452 }, -- Camp Narache
    AmmenValeStart = { width = 1818.750, height = 1212.500, xOffset = 12281.294, yOffset = 6270.696, mapID = 6456 }, -- Ammen Vale
    Ogrimmar1_ = { width = 362.090, height = 241.390, xOffset = 21230.745, yOffset = 10867.554, mapID = 6020 }, -- Orgrimmar
    ShadowthreadCave2_ = { width = 480.000, height = 320.000, xOffset = 15926.775, yOffset = 1764.824, mapID = 6021 }, -- Shadowthread Cave
    FelRock3_ = { width = 279.601, height = 186.400, xOffset = 15816.975, yOffset = 2588.124, mapID = 6022 }, -- Fel Rock
    BanethilBarrowden4_ = { width = 230.010, height = 153.340, xOffset = 15381.770, yOffset = 2918.154, mapID = 6023 }, -- Ban'ethil Barrow Den
    BanethilBarrowden5_ = { width = 380.010, height = 253.340, xOffset = 15331.770, yOffset = 2868.154, mapID = 6024 }, -- Ban'ethil Barrow Den
    PalemaneRock6_ = { width = 350.010, height = 233.340, xOffset = 16486.770, yOffset = 15063.154, mapID = 6025 }, -- Palemane Rock
    TheVentureCoMine7_ = { width = 741.000, height = 494.000, xOffset = 17884.775, yOffset = 14235.824, mapID = 6026 }, -- The Venture Co. Mine
    BurningBladeCoven8_ = { width = 266.000, height = 177.333, xOffset = 21233.275, yOffset = 12794.324, mapID = 6027 }, -- Burning Blade Coven
    TiragardeKeep10_ = { width = 125.001, height = 83.334, xOffset = 22119.274, yOffset = 13003.157, mapID = 6028 }, -- Tiragarde Keep
    TiragardeKeep11_ = { width = 125.001, height = 83.334, xOffset = 22119.274, yOffset = 13003.157, mapID = 6029 }, -- Tiragarde Keep
    SkullRock12_ = { width = 270.000, height = 180.000, xOffset = 21695.775, yOffset = 11219.324, mapID = 6030 }, -- Skull Rock
    TwilightsRun13_ = { width = 252.510, height = 168.340, xOffset = 16905.520, yOffset = 18983.154, mapID = 6031 }, -- Twilight's Run
    TheSlitheringScar14_ = { width = 382.500, height = 255.000, xOffset = 18050.525, yOffset = 20729.824, mapID = 6032 }, -- The Slithering Scar
    TheNoxiousLair15_ = { width = 750.000, height = 500.000, xOffset = 19256.775, yOffset = 20439.824, mapID = 6033 }, -- The Noxious Lair
    TheGapingChasm16_ = { width = 885.000, height = 590.000, xOffset = 20679.275, yOffset = 21699.824, mapID = 6034 }, -- The Gaping Chasm
    CavernsofTime17_ = { width = 1107.510, height = 738.340, xOffset = 21230.520, yOffset = 20755.654, mapID = 6035 }, -- Caverns of Time
    CavernsofTime18_ = { width = 1306.000, height = 870.667, xOffset = 20774.275, yOffset = 20836.491, mapID = 6036 }, -- Caverns of Time
    DustwindCave19_ = { width = 258.000, height = 172.000, xOffset = 21689.275, yOffset = 11828.574, mapID = 6037 }, -- Dustwind Cave
    WailingCavernsBarrens20_ = { width = 570.000, height = 380.000, xOffset = 18969.275, yOffset = 13289.824, mapID = 6038 }, -- Wailing Caverns
    MaraudonOutside21_ = { width = 600.000, height = 400.000, xOffset = 13981.275, yOffset = 14049.824, mapID = 6039 }, -- Maraudon
    MaraudonOutside22_ = { width = 560.020, height = 373.347, xOffset = 13901.765, yOffset = 13892.151, mapID = 6040 }, -- Maraudon
    TidesHollow2_ = { width = 375.000, height = 250.000, xOffset = 10835.712, yOffset = 7306.530, mapID = 6042 }, -- Tides' Hollow
    StillpineHold3_ = { width = 474.990, height = 316.660, xOffset = 11714.267, yOffset = 5675.700, mapID = 6043 }, -- Stillpine Hold
  },
  [2] = { -- Eastern Kingdoms
    Northshire = { width = 968.750, height = 645.834, xOffset = 17984.467, yOffset = 19747.236, mapID = 6170 }, -- Northshire Valley
    ColdridgeValley = { width = 964.583, height = 643.750, xOffset = 17192.800, yOffset = 17138.904, mapID = 6176 }, -- Coldridge Valley
    DeathknellStart = { width = 1089.584, height = 727.083, xOffset = 16024.050, yOffset = 8905.571, mapID = 6454 }, -- Deathknell
    SunstriderIsleStart = { width = 1600.000, height = 1066.667, xOffset = 21155.300, yOffset = 2743.022, mapID = 6455 }, -- Sunstrider Isle
    Fargodeepmine1_ = { width = 240.000, height = 160.000, xOffset = 17890.217, yOffset = 20876.404, mapID = 6001 }, -- Fargodeep Mine
    Fargodeepmine2_ = { width = 255.000, height = 170.000, xOffset = 17882.717, yOffset = 20886.404, mapID = 6002 }, -- Fargodeep Mine
    EchoRidgeMine3_ = { width = 279.000, height = 186.000, xOffset = 18198.967, yOffset = 19676.404, mapID = 6003 }, -- Echo Ridge Mine
    GoldCoastQuarry4_ = { width = 262.500, height = 175.000, xOffset = 16075.717, yOffset = 21606.404, mapID = 6004 }, -- Gold Coast Quarry
    JangolodeMine5_ = { width = 277.000, height = 184.666, xOffset = 16601.467, yOffset = 20975.071, mapID = 6005 }, -- Jangolode Mine
    ColdridgePass6_ = { width = 330.000, height = 220.000, xOffset = 17926.967, yOffset = 17196.404, mapID = 6006 }, -- Coldridge Pass
    TheGrizzledDen7_ = { width = 505.500, height = 337.000, xOffset = 18139.217, yOffset = 16489.404, mapID = 6007 }, -- The Grizzled Den
    FrostmaneHold8_ = { width = 341.883, height = 234.391, xOffset = 17323.906, yOffset = 16661.190, mapID = 6008 }, -- Frostmane Hold
    FrostmaneHovel9_ = { width = 266.490, height = 177.660, xOffset = 17663.722, yOffset = 17622.074, mapID = 6009 }, -- Frostmane Hovel
    GnomereganEntrance10_ = { width = 730.487, height = 467.232, xOffset = 17089.038, yOffset = 15939.291, mapID = 6010 }, -- Gnomeregan
    GolBolarQuarry11_ = { width = 374.010, height = 249.340, xOffset = 19714.962, yOffset = 16663.234, mapID = 6011 }, -- Gol'Bolar Quarry
    NightWebsHollow12_ = { width = 220.000, height = 146.667, xOffset = 16151.967, yOffset = 9053.071, mapID = 6012 }, -- Night Web's Hollow
    ScarletMonasteryEntrance13_ = { width = 204.990, height = 136.660, xOffset = 18831.972, yOffset = 8227.574, mapID = 6013 }, -- Scarlet Monastery
    BlackrockMountain14_ = { width = 712.500, height = 475.000, xOffset = 18933.217, yOffset = 18501.404, mapID = 6014 }, -- Blackrock Mountain
    BlackrockMountain15_ = { width = 255.000, height = 170.000, xOffset = 19316.967, yOffset = 18656.404, mapID = 6015 }, -- Blackrock Mountain
    BlackrockMountain16_ = { width = 760.024, height = 506.683, xOffset = 18799.453, yOffset = 18263.063, mapID = 6016 }, -- Blackrock Mountain
    DeadminesWestfall17_ = { width = 450.000, height = 300.000, xOffset = 16379.467, yOffset = 22231.404, mapID = 6017 }, -- The Deadmines
    Uldaman18_ = { width = 562.500, height = 375.000, xOffset = 20920.717, yOffset = 17131.404, mapID = 6018 }, -- Uldaman
    JasperlodeMine19_ = { width = 323.250, height = 215.500, xOffset = 18617.842, yOffset = 20161.404, mapID = 6019 }, -- Jasperlode Mine
    AmaniCatacombs1_ = { width = 300.000, height = 200.000, xOffset = 22951.966, yOffset = 5866.355, mapID = 6041 }, -- Amani Catacombs
  },
}
for continent, maps in pairs(PatchMaps) do
	local zoneData = WorldMapSize[continent].zoneData;
	for mapName, data in pairs(maps) do
		if not zoneData[mapName] then zoneData[mapName] = data; end
	end
end
PatchMaps = nil;

local zeroData;
zeroData = { xOffset = 0, height = 0, yOffset = 0, width = 0, __index = function() return zeroData end };
setmetatable(zeroData, zeroData);
setmetatable(WorldMapSize, zeroData);

for continent, zones in pairs(Astrolabe.ContinentList) do
	local mapData = WorldMapSize[continent];
	for index, mapName in pairs(zones) do
		if not ( mapData.zoneData[mapName] ) then
			--WE HAVE A PROBLEM!!!
			ChatFrame1:AddMessage("Astrolabe is missing data for "..(select(index, GetMapZones(continent)) or mapName)..".");
			mapData.zoneData[mapName] = zeroData;
		end
		mapData[index] = mapData.zoneData[mapName];
		mapData.zoneData[mapName] = nil;
	end
end


-- register this library with AstrolabeMapMonitor, this will cause a full update if PLAYER_LOGIN has already fired
local AstrolabeMapMonitor = DongleStub("AstrolabeMapMonitor");
AstrolabeMapMonitor:RegisterAstrolabeLibrary(Astrolabe, LIBRARY_VERSION_MAJOR);


QH_Astrolabe_Ready = true
