#region License
/* FNA - XNA4 Reimplementation for Desktop Platforms
 * Copyright 2009-2022 Ethan Lee and the MonoGame Team
 *
 * Released under the Microsoft Public License.
 * See LICENSE for details.
 */
#endregion

#region CASE_SENSITIVITY_HACK Option
// #define CASE_SENSITIVITY_HACK
/* On Linux, the file system is case sensitive.
 * This means that unless you really focused on it, there's a good chance that
 * your filenames are not actually accurate! The result: File/DirectoryNotFound.
 * This is a quick alternative to MONO_IOMAP=all, but the point is that you
 * should NOT depend on either of these two things. PLEASE fix your paths!
 * -flibit
 */
#endregion

#region Using Statements
using System;
using System.IO;
#endregion

namespace Microsoft.Xna.Framework
{
	public static class TitleContainer
	{
		#region Public Static Methods

		public static Stream OpenStream(string name)
		{
			string safeName = MonoGame.Utilities.FileHelpers.NormalizeFilePathSeparators(name);

#if CASE_SENSITIVITY_HACK
			if (Path.IsPathRooted(safeName))
			{
				safeName = GetCaseName(safeName);
			}
			safeName = GetCaseName(Path.Combine(TitleLocation.Path, safeName));
#endif
			if (Path.IsPathRooted(safeName))
			{
				return File.OpenRead(ResolveCaseInsensitive(safeName));
			}
			return File.OpenRead(ResolveCaseInsensitive(Path.Combine(TitleLocation.Path, safeName)));
		}

		#endregion

		#region Internal Static Methods

		internal static IntPtr ReadToPointer(string name, out IntPtr size)
		{
			string safeName = MonoGame.Utilities.FileHelpers.NormalizeFilePathSeparators(name);

#if CASE_SENSITIVITY_HACK
			if (Path.IsPathRooted(safeName))
			{
				safeName = GetCaseName(safeName);
			}
			safeName = GetCaseName(Path.Combine(TitleLocation.Path, safeName));
#endif
			string realName;
			if (Path.IsPathRooted(safeName))
			{
				realName = safeName;
			}
			else
			{
				realName = Path.Combine(TitleLocation.Path, safeName);
			}
			realName = ResolveCaseInsensitive(realName);
			if (!File.Exists(realName))
			{
				throw new FileNotFoundException(realName);
			}
			return FNAPlatform.ReadFileToPointer(realName, out size);
		}

		#endregion

		#region HarmonyOS case-insensitive content paths

		// WP7/WP8 XAPs were authored for a case-insensitive filesystem. On the
		// case-sensitive HarmonyOS sandbox, a game asking for "Content/fonts/x"
		// fails when the XAP stored "Content/Fonts/x". Resolve each path
		// component case-insensitively as a fallback.
		private static string ResolveCaseInsensitive(string path)
		{
			try
			{
				if (!Path.IsPathRooted(path) || File.Exists(path))
				{
					return path;
				}
				string[] parts = path.Split(Path.DirectorySeparatorChar);
				string current = Path.DirectorySeparatorChar.ToString();
				for (int i = 1; i < parts.Length; i += 1)
				{
					string part = parts[i];
					if (part.Length == 0)
					{
						continue;
					}
					string candidate = Path.Combine(current, part);
					bool last = i == parts.Length - 1;
					if (last)
					{
						if (File.Exists(candidate))
						{
							return candidate;
						}
						foreach (string file in Directory.GetFiles(current))
						{
							if (string.Equals(Path.GetFileName(file), part, StringComparison.OrdinalIgnoreCase))
							{
								Console.Error.WriteLine("[FNA] case-resolved " + path + " -> " + file);
								return file;
							}
						}
						return path;
					}
					if (Directory.Exists(candidate))
					{
						current = candidate;
						continue;
					}
					bool found = false;
					foreach (string dir in Directory.GetDirectories(current))
					{
						if (string.Equals(Path.GetFileName(dir), part, StringComparison.OrdinalIgnoreCase))
						{
							current = dir;
							found = true;
							break;
						}
					}
					if (!found)
					{
						return path;
					}
				}
				return path;
			}
			catch
			{
				return path;
			}
		}

		#endregion

		#region Private Static fcaseopen Method

#if CASE_SENSITIVITY_HACK
		private static string GetCaseName(string name)
		{
			if (File.Exists(name))
			{
				return name;
			}

			string[] splits = name.Split(Path.DirectorySeparatorChar);
			splits[0] = "/";
			int i;

			// The directories...
			for (i = 1; i < splits.Length - 1; i += 1)
			{
				splits[0] += SearchCase(
					splits[i],
					Directory.GetDirectories(splits[0])
				);
			}

			// The file...
			splits[0] += SearchCase(
				splits[i],
				Directory.GetFiles(splits[0])
			);

			// Finally.
			splits[0] = splits[0].Remove(0, 1);
			FNALoggerEXT.LogError(
				"Case sensitivity!\n\t" +
				name.Substring(TitleLocation.Path.Length) + "\n\t" +
				splits[0].Substring(TitleLocation.Path.Length)
			);
			return splits[0];
		}

		private static string SearchCase(string name, string[] list)
		{
			foreach (string l in list)
			{
				string li = l.Substring(l.LastIndexOf("/") + 1);
				if (name.ToLower().Equals(li.ToLower()))
				{
					return Path.DirectorySeparatorChar + li;
				}
			}
			// If you got here, get ready to crash!
			return Path.DirectorySeparatorChar + name;
		}
#endif

		#endregion
	}
}

