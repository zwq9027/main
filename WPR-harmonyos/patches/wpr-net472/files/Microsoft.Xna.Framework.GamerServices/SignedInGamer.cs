using WPR.WindowsCompability;
using WPR.Common;

using Microsoft.EntityFrameworkCore;

using System.Linq;
using System.Threading.Tasks;
using System.Collections.Generic;
using System.Threading;
using System;

namespace Microsoft.Xna.Framework.GamerServices
{
    public sealed class SignedInGamer : Gamer
    {
        private const int DelaySignedInMillis = 2000;
        private static bool FirstSignInSessionDone = false;

        private PlayerIndex _PlayerIndex;

        public event EventHandler<EventArgs> AvatarChanged;
        
        public static void Reset()
        {
            FirstSignInSessionDone = false;
        }

        public static event EventHandler<SignedInEventArgs> SignedIn
        {
            add
            {
                if (value != null)
                {
                    if (FirstSignInSessionDone)
                    {
                        value.Invoke(null, new SignedInEventArgs(_SignedInGamers[0]));
                    } else
                    {
                        Task.Delay(DelaySignedInMillis).ContinueWith(previous =>
                        {
                            FirstSignInSessionDone = true;
                            value.Invoke(null, new SignedInEventArgs(_SignedInGamers[0]));
                        });
                    }
                }
            }
            remove
            {
            }
        }

        public static event EventHandler<SignedOutEventArgs> SignedOut;

        internal SignedInGamer()
        {
        }

        public IAsyncResult BeginGetAchievements(AsyncCallback? callback, Object? asyncState)
        {
            // This HAP intentionally ships no SQLite/EF native database. Do not
            // even try to open AchievementContext: the failed SQLite load and
            // huge EF exception stack cause significant GC/thread churn while the
            // game is loading content on another thread. Achievements are optional
            // for running a game, so complete immediately with an empty list.
            return Task.Run(() =>
            {
                AchievementCollection collection = new AchievementCollection();
                if (callback != null)
                {
                    var completeSource = new TaskCompletionSource<AchievementCollection>(asyncState);
                    completeSource.SetResult(collection);
                    callback(completeSource.Task);
                }
                return collection;
            });
        }

        public AchievementCollection EndGetAchievements(IAsyncResult result)
        {
            Task<AchievementCollection>? collectResult = result as Task<AchievementCollection>;
            return collectResult!.GetAwaiter().GetResult();
        }

        public AchievementCollection GetAchievements() => this.EndGetAchievements(this.BeginGetAchievements(null, null));

        public IAsyncResult BeginAwardAchievement(string achievementKey, AsyncCallback callback,
            object state)
        {
            // No achievement database in this HAP; complete as a no-op.
            return Task.Run(() =>
            {
                if (callback != null)
                {
                    TaskCompletionSource<bool> source = new TaskCompletionSource<bool>(state);
                    source.SetResult(true);
                    callback(source.Task);
                }
                return Task.CompletedTask;
            });
        }

        public void EndAwardAchievement(IAsyncResult result)
        {
        }

        public void AwardAchievement(string achievementKey) => EndAwardAchievement(BeginAwardAchievement(achievementKey, null, null));

        public FriendCollection GetFriends()
        {
            throw new NotImplementedException();
        }

        public bool IsFriend(Gamer gamer)
        {
            throw new NotImplementedException();
        }
        public AvatarDescription Avatar
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public GameDefaults GameDefaults
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public bool IsGuest => false;

        public bool IsSignedInToLive
        {
            get
            {
                return true;
            }
        }

        public int PartySize
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public PlayerIndex PlayerIndex
        {
            get => _PlayerIndex;
            set => _PlayerIndex = value;
        }

        public GamerPresence Presence
        {
            get
            {
                throw new NotImplementedException();
            }
        }

        public GamerPrivileges Privileges
        {
            get
            {
                throw new NotImplementedException();
            }
        }

    }
}
