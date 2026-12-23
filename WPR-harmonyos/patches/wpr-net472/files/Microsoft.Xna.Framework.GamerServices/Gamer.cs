using System;
using System.Collections.Generic;
using System.Threading.Tasks;

using Microsoft.EntityFrameworkCore;
using System.Linq;

using WPR.Common;

namespace Microsoft.Xna.Framework.GamerServices
{
    public abstract class Gamer : IDisposable
    {
        internal static SignedInGamerCollection _SignedInGamers;

        private LeaderboardWriter _LeaderboardWriter;
        private String _GamerTag;

        internal Gamer()
        {
            _LeaderboardWriter = new LeaderboardWriter();
            _GamerTag = Configuration.Current.GamerTag ?? "HarryDirk";
        }

        static Gamer()
        {
            _SignedInGamers = new SignedInGamerCollection(new List<SignedInGamer>{
                new SignedInGamer() { PlayerIndex = PlayerIndex.One }
            });
        }

        public IAsyncResult BeginGetProfile(AsyncCallback callback, object asyncState)
        {
            return Task.Run(async () =>
            {
                // Provide a valid profile even when the optional achievement
                // database (EF/SQLite) is unavailable in the HarmonyOS HAP.
                GamerProfile profile = new GamerProfile
                {
                    GamerZone = GamerZone.Underground,
                    Region = System.Globalization.RegionInfo.CurrentRegion,
                    Reputation = 100.0f,
                    Motto = ""
                };
                try
                {
                    var earnedIte = AchievementContext.Current.Achievements!.Where(a => a.IsEarned);
                    profile.TotalAchievements = await earnedIte.CountAsync();
                    profile.GamerScore = await earnedIte.SumAsync(a => a.GamerScore);
                }
                catch (Exception ex)
                {
                    try
                    {
                        Log.Error(LogCategory.GamerServices, $"Profile database unavailable; using defaults:\n{ex}");
                    }
                    catch
                    {
                    }
                }

                if (callback != null)
                {
                    TaskCompletionSource<GamerProfile> source = new TaskCompletionSource<GamerProfile>(asyncState);
                    source.SetResult(profile);
                    callback(source.Task);
                }

                return profile;
            });
        }

        public GamerProfile EndGetProfile(IAsyncResult result)
        {
            return (result as Task<GamerProfile>)!.GetAwaiter().GetResult();
        }

        public GamerProfile GetProfile() => EndGetProfile(BeginGetProfile(null, null));

        public override string ToString()
        {
            throw new NotImplementedException();
        }

        public static IAsyncResult BeginGetPartnerToken(
          string audienceUri,
          AsyncCallback callback,
          object asyncState)
        {
            return StubUtils.ForeverTask;
        }

        public string Gamertag
        {
            get => _GamerTag;
            set => _GamerTag = value;
        }

        public string DisplayName => _GamerTag;

        public void Dispose()
        {
            IsDisposed = true;
        }

        public bool IsDisposed
        {
            get;
            set;
        }

        public static SignedInGamerCollection SignedInGamers
        {
            get
            {
                return _SignedInGamers;
            }
        }

        public object Tag
        {
            get;
            set;
        }

        public LeaderboardWriter LeaderboardWriter
        {
            get => _LeaderboardWriter;
        }
    }
}
