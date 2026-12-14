using TaleWorlds.CampaignSystem;
using TaleWorlds.Core;
using TaleWorlds.MountAndBlade;

namespace Brainrot
{
    internal sealed class BrainrotHiddenMount : AgentComponent
    {
        private Agent horse;
        private MBAgentVisuals hiddenVisuals;

        internal BrainrotHiddenMount(Agent rider) : base(rider)
        {
            UpdateHorse(rider.MountAgent);
        }

        internal static bool AppliesTo(BasicCharacterObject character)
        {
            if (character == null || character.IsHero) return false;
            TroopReplacementConfig config = BrainrotSubModule.ReplacementConfig;
            return config.HidesMount(character.StringId) ||
                config.HidesMount((character as CharacterObject)?.OriginalCharacter?.StringId);
        }

        public override void OnMount(Agent mount) => UpdateHorse(mount);
        public override void OnTick(float dt) => UpdateHorse(Agent.MountAgent);
        public override void OnDismount(Agent mount) => RestoreHorse();
        public override void OnAgentRemoved() => RestoreHorse();
        public override void OnComponentRemoved() => RestoreHorse();

        private void UpdateHorse(Agent mount)
        {
            if (mount?.Mission == null || mount.RiderAgent != Agent || !mount.IsActive())
            {
                RestoreHorse();
                return;
            }
            if (horse != mount) RestoreHorse();

            horse = mount;
            MBAgentVisuals visuals = mount.AgentVisuals;
            if (visuals == null || !visuals.IsValid() || !visuals.GetVisible()) return;

            // Only the mount's visual is hidden. The native mount agent still carries the rider.
            visuals.SetVisible(false);
            hiddenVisuals = visuals;
        }

        private void RestoreHorse()
        {
            // Only restore visibility when this component hid a mount that can still be ridden.
            if (hiddenVisuals != null && horse?.Mission != null && horse.IsActive() && hiddenVisuals.IsValid())
                hiddenVisuals.SetVisible(true);
            hiddenVisuals = null;
            horse = null;
        }
    }
}
