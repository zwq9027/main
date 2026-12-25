#region License
/* FNA - XNA4 Reimplementation for Desktop Platforms
 * Copyright 2009-2022 Ethan Lee and the MonoGame Team
 *
 * Released under the Microsoft Public License.
 * See LICENSE for details.
 */
#endregion

#region Using Statements
using System;
using System.IO;

using Microsoft.Xna.Framework.Media;
#endregion

namespace Microsoft.Xna.Framework.Content
{
	internal class SongReader : ContentTypeReader<Song>
	{
		#region Private Supported File Extensions Variable

		static string[] supportedExtensions = new string[] { ".ogg", ".oga" };

		#endregion

		#region Internal Filename Normalizer Method

		internal static string Normalize(string fileName)
		{
			return Normalize(fileName, supportedExtensions);
		}

		#endregion

		#region Protected Read Method

		protected internal override Song Read(ContentReader input, Song existingInstance)
		{
			string path = MonoGame.Utilities.FileHelpers.ResolveRelativePath(
				Path.Combine(
					input.ContentManager.RootDirectoryFullPath,
					input.AssetName
				),
				input.ReadString()
			);

			/* The path string includes the ".wma" extension. Let's see if this
			 * file exists in a format we actually support...
			 */
			int durationMs = input.ReadInt32();
			string supported = Normalize(path.Substring(0, path.Length - 4));
			if (!String.IsNullOrEmpty(supported))
			{
				return new Song(supported, durationMs);
			}

			/* OHOS: WMA music cannot be decoded by this port's FAudio (OGG
			 * only). Return a silent placeholder instead of throwing so games
			 * that load their music during startup (e.g. ilomilo) do not fail
			 * their loading thread.
			 */
			if (File.Exists(path))
			{
				Song silent = new Song(path, durationMs);
				silent.IsSilent = true;
				return silent;
			}

			throw new ContentLoadException();
		}

		#endregion
	}
}
