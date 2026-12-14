using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Xml;
using TaleWorlds.CampaignSystem;
using TaleWorlds.CampaignSystem.CharacterCreationContent;
using TaleWorlds.Core;
using TaleWorlds.ObjectSystem;

namespace Brainrot
{
    internal static class BrainrotHeroSkins
    {
        internal sealed class Skin
        {
            internal string Id;
            internal string Name;
            internal ItemObject Item;
        }

        private static readonly string DirectoryPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Brainrot", "HeroSkins");
        private static Campaign campaign;
        private static HeroSkinPreferences preferences;
        private static Dictionary<string, string> pending;
        private static readonly Dictionary<CultureObject, List<string>> CultureSkins =
            new Dictionary<CultureObject, List<string>>();
        internal static int Revision { get; private set; }

        private static bool EnsureCampaign()
        {
            if (Campaign.Current == null || string.IsNullOrEmpty(Campaign.Current.UniqueGameId)) return false;
            if (ReferenceEquals(campaign, Campaign.Current)) return true;
            campaign = Campaign.Current;
            pending = null;
            CultureSkins.Clear();
            try { preferences = HeroSkinPreferences.Load(DirectoryPath, campaign.UniqueGameId); }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Hero skin preferences unavailable; using defaults: " + error.Message);
                preferences = new HeroSkinPreferences { CampaignId = campaign.UniqueGameId };
            }
            Revision++;
            return true;
        }

        internal static void InitializeCampaign()
        {
            if (!EnsureCampaign()) return;

            try
            {
                int previousCount = preferences.Automatic.Count;
                Hero player = CharacterObject.PlayerCharacter?.HeroObject;
                foreach (Hero hero in Hero.AllAliveHeroes)
                {
                    // The player's culture can still change during character creation.
                    if (hero != player) AssignAutomaticSkin(hero);
                }
                int assigned = preferences.Automatic.Count - previousCount;
                if (assigned > 0) SaveAutomaticSkins();
                BrainrotPreviewLog.Write("Noble skins initialized: assigned " + assigned +
                    ", total " + preferences.Automatic.Count + ".");
            }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Could not initialize noble appearances: " + error.Message);
            }
        }

        internal static bool Eligible(Hero hero)
        {
            if (hero == null || Campaign.Current == null) return false;
            if (hero == Hero.MainHero) return true;

            Clan playerClan = Clan.PlayerClan;
            return playerClan != null && hero.Clan == playerClan;
        }

        internal static CharacterObject Character(string characterId)
        {
            if (string.IsNullOrEmpty(characterId) || Campaign.Current == null) return null;
            return MBObjectManager.Instance.GetObject<CharacterObject>(characterId);
        }

        internal static List<Skin> Available()
        {
            var skins = new List<Skin>();
            string path = TroopReplacementConfig.FindConfigPath("character_replacements.xml");
            if (path == null) return skins;
            var xml = new XmlDocument();
            xml.Load(path);
            var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (XmlElement entry in xml.SelectNodes("/BrainrotCharacters/Character"))
            {
                string id = entry.GetAttribute("id").Trim();
                if (id.Length == 0 || !ids.Add(id)) continue;
                ItemObject item = MBObjectManager.Instance.GetObject<ItemObject>(id + TroopReplacementConfig.CostumeSuffix);
                if (item?.ArmorComponent == null || item.MultiMeshName != entry.GetAttribute("mesh") ||
                    !BrainrotPartyPreview.TryProbeMesh(item, out _)) continue;
                string name = entry.GetAttribute("display_name").Trim();
                if (name.Length == 0) name = item.Name.ToString();
                if (name.EndsWith(" Costume", StringComparison.OrdinalIgnoreCase)) name = name.Substring(0, name.Length - 8);
                skins.Add(new Skin { Id = id, Name = name, Item = item });
            }
            return skins.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        }

        internal static string ManualSelection(Hero hero)
        {
            if (string.IsNullOrEmpty(hero?.StringId) || !Eligible(hero) || !EnsureCampaign()) return null;
            (pending ?? preferences.Heroes).TryGetValue(hero.StringId, out string key);
            return key;
        }

        internal static string Selection(Hero hero)
        {
            string skin = ManualSelection(hero) ?? AutomaticSelection(hero);
            return string.IsNullOrEmpty(skin) ? null : skin;
        }

        internal static string AutomaticSelection(Hero hero)
        {
            if (hero?.IsLord != true || !EnsureCampaign()) return null;
            if (Game.Current?.GameStateManager?.ActiveState is CharacterCreationState && hero == Hero.MainHero)
                return null;

            int previousCount = preferences.Automatic.Count;
            string skin = AssignAutomaticSkin(hero);
            if (preferences.Automatic.Count != previousCount) SaveAutomaticSkins();
            return skin;
        }

        private static string AssignAutomaticSkin(Hero hero)
        {
            if (hero?.IsLord != true || string.IsNullOrEmpty(hero.StringId)) return null;
            if (preferences.Automatic.TryGetValue(hero.StringId, out string assigned)) return assigned;
            if (hero.Culture == null) return null;

            if (!CultureSkins.TryGetValue(hero.Culture, out List<string> candidates))
            {
                candidates = BuildCultureSkins(hero.Culture);
                CultureSkins.Add(hero.Culture, candidates);
            }
            if (candidates.Count == 0) return null;

            // Use a stable seed so the initial choice is independent of visit order and game RNG.
            using (var hash = SHA256.Create())
            {
                byte[] seed = Encoding.UTF8.GetBytes(preferences.CampaignId + "\0" + hero.StringId);
                uint index = BitConverter.ToUInt32(hash.ComputeHash(seed), 0) % (uint)candidates.Count;
                assigned = candidates[(int)index];
            }
            preferences.Automatic.Add(hero.StringId, assigned);
            return assigned;
        }

        private static List<string> BuildCultureSkins(CultureObject culture)
        {
            var skins = new SortedSet<string>(StringComparer.Ordinal);
            var seen = new HashSet<CharacterObject>();
            var remaining = new Stack<CharacterObject>();
            remaining.Push(culture.BasicTroop);
            remaining.Push(culture.EliteBasicTroop);

            // Minor cultures may share a tree in the game data. Follow the actual upgrade links.
            while (remaining.Count > 0)
            {
                CharacterObject troop = remaining.Pop();
                if (troop == null || !seen.Add(troop)) continue;
                if (!string.IsNullOrEmpty(troop.StringId) &&
                    BrainrotSubModule.ReplacementConfig.TryGetItemId(troop.StringId, out string itemId) &&
                    TryGetCostume(itemId, out _))
                {
                    skins.Add(itemId.Substring(0, itemId.Length - TroopReplacementConfig.CostumeSuffix.Length));
                }
                foreach (CharacterObject upgrade in troop.UpgradeTargets ?? Array.Empty<CharacterObject>())
                    remaining.Push(upgrade);
            }
            return skins.ToList();
        }

        private static void SaveAutomaticSkins()
        {
            try { preferences.Save(DirectoryPath); }
            catch (Exception error)
            {
                BrainrotPreviewLog.Write("Could not save noble appearances: " + error.Message);
            }
        }

        internal static bool TryGetItem(BasicCharacterObject character, out ItemObject item)
        {
            item = null;
            var hero = (character as CharacterObject)?.HeroObject;
            string selection = Selection(hero);
            return selection != null && BrainrotSubModule.ReplacementConfig.CharacterIds.Contains(selection) &&
                TryGetCostume(selection + TroopReplacementConfig.CostumeSuffix, out item);
        }

        internal static bool TryGetCostume(string itemId, out ItemObject item)
        {
            item = null;
            var resolved = MBObjectManager.Instance?.GetObject<ItemObject>(itemId);
            if (resolved?.ArmorComponent == null || string.IsNullOrEmpty(resolved.MultiMeshName) ||
                !BrainrotPartyPreview.TryProbeMesh(resolved, out _)) return false;
            item = resolved;
            return true;
        }

        internal static void Begin()
        {
            if (EnsureCampaign()) pending = new Dictionary<string, string>(preferences.Heroes);
            Revision++;
        }

        internal static void Choose(Hero hero, string skin)
        {
            if (string.IsNullOrEmpty(hero?.StringId) || !Eligible(hero) || !EnsureCampaign() || pending == null) return;
            if (skin == null) pending.Remove(hero.StringId);
            else pending[hero.StringId] = skin;
            Revision++;
        }

        internal static void Reset()
        {
            if (preferences != null && pending != null) pending = new Dictionary<string, string>(preferences.Heroes);
            Revision++;
        }

        internal static void Commit()
        {
            if (!EnsureCampaign() || pending == null) return;
            var previousChoices = preferences.Heroes;
            var next = new HeroSkinPreferences
            {
                CampaignId = preferences.CampaignId,
                Heroes = new Dictionary<string, string>(pending),
                Automatic = preferences.Automatic
            };
            next.Save(DirectoryPath);
            preferences = next;
            Revision++;
            BrainrotCampaignMapVisuals.RefreshChangedParties(previousChoices, next.Heroes);
            BrainrotPreviewLog.Write("Hero skin choices saved for campaign " + preferences.CampaignId);
        }

        internal static void End()
        {
            pending = null;
            Revision++;
        }
    }
}
